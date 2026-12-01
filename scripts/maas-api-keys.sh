# maas-api-keys.sh (sourced by scripts/assistant-provision.sh and scripts/assistant-free-key.sh): the MaaS API keys of
# one key name on one subscription, at maas-api, from a throwaway pod in parasol-maas-tiers as ServiceAccount
# maas-tier-client (the MaaS gateway is ClusterIP; the subscriptions admit that ServiceAccount's group).
#   maas_pod <pod name>                       start the pod (KEY_POD); the caller deletes it on exit
#   maas active | revoke-other [keep-id] | mint | revoke <id>
# maas reads KEY_NAME, KEY_SUB (subscription), KEY_TTL (e.g. 30d) and KEY_DESC. The key value appears only on stdout of
# mint, as "<id> <key>"; active prints the ids of the active keys of KEY_NAME; status lines go to stderr.
NS_T=parasol-maas-tiers
MAAS_PY_IMAGE=registry.access.redhat.com/ubi9/python-312@sha256:5a0471c98fc10017d011c16b7615cd1d7f157d796f89eb4900ca0dc6c87384cf
maas_pod() {
  KEY_POD="$1"
  oc -n "$NS_T" get configmap maas-tier-ca >/dev/null 2>&1 || oc -n "$NS_T" create configmap maas-tier-ca >/dev/null
  oc -n "$NS_T" annotate configmap maas-tier-ca service.beta.openshift.io/inject-cabundle=true --overwrite >/dev/null
  oc -n "$NS_T" run "$KEY_POD" --image="$MAAS_PY_IMAGE" --restart=Never --quiet --overrides='{"spec":{"volumes":[{"name":"ca","configMap":{"name":"maas-tier-ca"}}],"containers":[{"name":"'"$KEY_POD"'","image":"'"$MAAS_PY_IMAGE"'","command":["sleep","300"],"volumeMounts":[{"name":"ca","mountPath":"/etc/service-ca"}]}]}}' >/dev/null
  oc -n "$NS_T" wait --for=condition=Ready "pod/$KEY_POD" --timeout=120s >/dev/null
}
maas() {
  oc create token maas-tier-client -n "$NS_T" --duration=10m | oc -n "$NS_T" exec -i "$KEY_POD" -- \
    env GW=https://maas-default-gateway-openshift-default.openshift-ingress.svc.cluster.local \
      KEY_NAME="$KEY_NAME" KEY_SUB="$KEY_SUB" KEY_TTL="$KEY_TTL" KEY_DESC="$KEY_DESC" python3 -c '
import json, os, ssl, sys, urllib.request as u
ctx = ssl.create_default_context(cafile="/etc/service-ca/service-ca.crt")
tok, api, name = sys.stdin.read().strip(), os.environ["GW"] + "/maas-api/v1/api-keys", os.environ["KEY_NAME"]
def call(method, url, body=None):
    req = u.Request(url, None if body is None else json.dumps(body).encode(),
                    {"Authorization": "Bearer " + tok, "content-type": "application/json"}, method=method)
    return json.load(u.urlopen(req, context=ctx, timeout=30))
def active():
    return [k["id"] for k in call("POST", api + "/search", {}).get("data", []) if k["name"] == name and k["status"] == "active"]
if sys.argv[1] == "active":
    print("\n".join(active()))
elif sys.argv[1] == "revoke-other":
    keep = sys.argv[2] if len(sys.argv) > 2 else ""
    for i in active():
        if i != keep:
            print("MaaS key %s (%s) revoked: %s" % (i, name, call("DELETE", api + "/" + i)["status"]), file=sys.stderr)
elif sys.argv[1] == "mint":
    r = call("POST", api, {"name": name, "description": os.environ["KEY_DESC"],
                           "expiresIn": os.environ["KEY_TTL"], "subscription": os.environ["KEY_SUB"]})
    print(r["id"], r["key"])
elif sys.argv[1] == "revoke":
    print("MaaS key %s revoked: %s" % (sys.argv[2], call("DELETE", api + "/" + sys.argv[2])["status"]), file=sys.stderr)
' "$@"
}
