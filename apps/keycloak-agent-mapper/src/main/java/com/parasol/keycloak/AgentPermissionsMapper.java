package com.parasol.keycloak;

import java.util.ArrayList;
import java.util.Collection;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.function.Predicate;
import java.util.stream.Collectors;

import org.keycloak.models.ClientModel;
import org.keycloak.models.ClientSessionContext;
import org.keycloak.models.GroupModel;
import org.keycloak.models.KeycloakSession;
import org.keycloak.models.ProtocolMapperModel;
import org.keycloak.models.RealmModel;
import org.keycloak.models.RoleModel;
import org.keycloak.models.UserModel;
import org.keycloak.models.UserSessionModel;
import org.keycloak.protocol.oidc.mappers.AbstractOIDCProtocolMapper;
import org.keycloak.protocol.oidc.mappers.OIDCAccessTokenMapper;
import org.keycloak.protocol.oidc.mappers.OIDCAttributeMapperHelper;
import org.keycloak.protocol.oidc.mappers.TokenIntrospectionTokenMapper;
import org.keycloak.protocol.oidc.mappers.UserInfoTokenMapper;
import org.keycloak.provider.ProviderConfigProperty;
import org.keycloak.representations.AccessToken;
import org.keycloak.representations.IDToken;

/**
 * "Agent effective permissions": on a token for an agent principal (the service-account user of an agent client, or
 * a user an admin typed {@code type=agent}) with an admin-set {@code owner}, writes the rights of that owner as they
 * are now, in the shape the MCP gateway reads for people:
 * <ul>
 * <li>{@code resource_access.<server client>.roles} = the owner's effective {@code tool:*} client roles ∩ the
 * composites of realm role {@code agent-ceiling} ∩ the owner's {@code agent_tools} ticks; each such client is also
 * added to {@code aud} (the agent client has no {@code roles} scope, so nothing else fills either);</li>
 * <li>{@code groups} = the owner's groups that carry attribute {@code agent-ceiling=true};</li>
 * <li>{@code owner}, {@code owner_enabled}, and {@code owner_name} while the owner is active.</li>
 * </ul>
 * Computed at every token issue, so a change to the owner, the ceiling or the ticks shows in the next token. Fails
 * closed: a missing, disabled or non-human owner gives {@code owner_enabled=false} and no tools or groups.
 */
public class AgentPermissionsMapper extends AbstractOIDCProtocolMapper
        implements OIDCAccessTokenMapper, TokenIntrospectionTokenMapper, UserInfoTokenMapper {

    public static final String PROVIDER_ID = "agent-effective-permissions";
    static final String CEILING_ROLE = "agent-ceiling";
    static final String CEILING_GROUP_ATTR = "agent-ceiling";
    static final String TICKS_ATTR = "agent_tools";
    static final String TOOL_PREFIX = "tool:";

    /** A tool role and the client (MCP server) that owns it. */
    public record ToolRole(String client, String role) {
    }

    private static final List<ProviderConfigProperty> CONFIG = new ArrayList<>();
    static {
        OIDCAttributeMapperHelper.addIncludeInTokensConfig(CONFIG, AgentPermissionsMapper.class);
    }

    @Override public String getId() { return PROVIDER_ID; }
    @Override public String getDisplayType() { return "Agent effective permissions"; }
    @Override public String getDisplayCategory() { return TOKEN_MAPPER_CATEGORY; }
    @Override public String getHelpText() {
        return "For agent principals: the owner's current tool roles (resource_access) and groups, capped by realm role '"
                + CEILING_ROLE + "' and groups marked " + CEILING_GROUP_ATTR + "=true, narrowed by the owner's "
                + TICKS_ATTR + ".";
    }
    @Override public List<ProviderConfigProperty> getConfigProperties() { return CONFIG; }

    @Override
    protected void setClaim(IDToken token, ProtocolMapperModel mapping, UserSessionModel userSession,
                            KeycloakSession session, ClientSessionContext ctx) {
        UserModel agent = userSession.getUser();
        String ownerName = agent.getFirstAttribute("owner");
        if (!isAgent(agent.getServiceAccountClientLink() != null, agent.getFirstAttribute("type"), ownerName)) {
            return;
        }
        RealmModel realm = userSession.getRealm();
        UserModel owner = session.users().getUserByUsername(realm, ownerName);
        boolean active = ownerActive(owner != null, owner != null && owner.isEnabled(),
                owner != null && owner.getServiceAccountClientLink() != null);

        RoleModel ceiling = realm.getRole(CEILING_ROLE);
        List<ToolRole> ceilingTools = ceiling == null ? List.of() : ceiling.getCompositesStream()
                .filter(r -> r.isClientRole() && r.getName().startsWith(TOOL_PREFIX))
                .map(r -> new ToolRole(((ClientModel) r.getContainer()).getClientId(), r.getName()))
                .toList();
        Map<String, List<String>> tools = effectiveTools(active, ceilingTools,
                t -> hasClientRole(realm, owner, t), active ? owner.getAttributeStream(TICKS_ATTR).toList() : List.of());

        for (Map.Entry<String, List<String>> e : tools.entrySet()) {
            if (token instanceof AccessToken at) {
                AccessToken.Access access = at.addAccess(e.getKey());
                e.getValue().forEach(access::addRole);
            }
            token.addAudience(e.getKey());
        }
        List<String> groups = !active ? List.of() : owner.getGroupsStream()
                .filter(g -> "true".equals(g.getFirstAttribute(CEILING_GROUP_ATTR)))
                .map(GroupModel::getName).sorted().toList();

        token.getOtherClaims().put("owner", ownerName);
        token.getOtherClaims().put("owner_enabled", active);
        if (active) {
            String name = String.join(" ", List.of(nz(owner.getFirstName()), nz(owner.getLastName()))).trim();
            token.getOtherClaims().put("owner_name", name.isEmpty() ? ownerName : name);
        }
        token.getOtherClaims().put("groups", new ArrayList<>(groups));
    }

    private static boolean hasClientRole(RealmModel realm, UserModel owner, ToolRole t) {
        ClientModel client = realm.getClientByClientId(t.client());
        RoleModel role = client == null ? null : client.getRole(t.role());
        return role != null && owner.hasRole(role);   // direct, composite and group-inherited
    }

    private static String nz(String s) {
        return s == null ? "" : s;
    }

    /** An agent principal: service account of an agent client, or typed agent by an admin; and an owner is set. */
    static boolean isAgent(boolean serviceAccount, String type, String owner) {
        return (serviceAccount || "agent".equals(type)) && owner != null && !owner.isBlank();
    }

    /** The owner counts only when it exists, is enabled and is a person (not another agent's service account). */
    static boolean ownerActive(boolean exists, boolean enabled, boolean serviceAccount) {
        return exists && enabled && !serviceAccount;
    }

    /**
     * Ceiling tool roles the owner holds and ticked, grouped by the client that owns each role (sorted):
     * the resource_access content. Nothing when the owner is not active.
     */
    static Map<String, List<String>> effectiveTools(boolean ownerActive, Collection<ToolRole> ceiling,
                                                    Predicate<ToolRole> ownerHolds, Collection<String> ticks) {
        if (!ownerActive) {
            return Map.of();
        }
        Set<String> ticked = Set.copyOf(ticks);
        return ceiling.stream()
                .filter(t -> ticked.contains(t.role().substring(TOOL_PREFIX.length())))
                .filter(ownerHolds)
                .collect(Collectors.groupingBy(ToolRole::client, TreeMap::new,
                        Collectors.mapping(ToolRole::role, Collectors.collectingAndThen(
                                Collectors.toCollection(TreeSet::new), List::copyOf))));
    }
}
