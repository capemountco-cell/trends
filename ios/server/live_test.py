#!/usr/bin/env python3
"""End-to-end check of a deployed forecast-api. Creates test rows and removes them again.
Usage: SUPABASE_ACCESS_TOKEN=... live_test.py <project-ref>
Uses a fake SerpApi key, so it can't spend credits. Refuses to run once real keys exist."""
import hashlib, json, os, secrets, sys, urllib.request, urllib.error, uuid
from concurrent.futures import ThreadPoolExecutor
ref = sys.argv[1]
def http(url, body, headers, raw=False):
    data = body.encode() if raw else json.dumps(body).encode()
    r = urllib.request.Request(url, data, {"Content-Type": "application/json", "User-Agent": "forecast-test", **headers})
    try:
        with urllib.request.urlopen(r, timeout=60) as x: return json.loads(x.read() or b"null")
    except urllib.error.HTTPError as e: return json.loads(e.read() or b"null")
def sql(q): return http(f"https://api.supabase.com/v1/projects/{ref}/database/query", {"query": q}, {"Authorization": "Bearer " + os.environ["SUPABASE_ACCESS_TOKEN"]})
device = "forecast-live-test-" + secrets.token_hex(8)
def api(action, token=None, admin=None, **b):
    h = {"x-forecast-device": device}
    if token: h["x-forecast-session"] = token
    if admin: h["x-forecast-admin"] = admin
    return http(f"https://{ref}.supabase.co/functions/v1/forecast-api", {"action": action, **b}, h)
bad = 0
def ok(name, cond, got=None):
    global bad
    print(("ok   " if cond else "FAIL ") + name + ("" if cond else f": {got}")); bad += not cond
if sql("select count(*)::int n from public.forecast_api_keys")[0]["n"]: sys.exit("Real keys exist. Not running.")
before = sql("select key, value from public.forecast_settings")
admin = secrets.token_urlsafe(32); ids = []
try:
    a, b = [api("session_create", name=n, pin="48215") for n in ("test a", "test b")]
    ids += [a["account"]["id"], b["account"]["id"]]
    ta, tb = a["session"]["token"], b["session"]["token"]
    ok("short PIN refused", api("session_create", pin="123")["error"]["code"] == "invalid_input")
    code = a["account"]["code"]
    ok("wrong PIN refused", api("session_login", code=code, pin="0000")["error"]["code"] == "wrong_login")
    r = api("session_login", code=code[:4] + "-" + code[4:].lower(), pin="48215"); ok("login by code and PIN", r["ok"], r)
    d = str(uuid.uuid4()); save = dict(id=d, name="My test", payload={"x": [0, 1.5]}, createdAt="2026-01-02T03:04:05Z")
    with ThreadPoolExecutor(4) as p: rs = list(p.map(lambda _: api("dashboard_save", ta, **save), range(4)))
    ok("four identical saves make one dashboard", all(x["ok"] for x in rs) and len(api("dashboards_list", ta)["dashboards"]) == 1, rs)
    ok("snapshot round-trips", api("dashboard_get", ta, id=d).get("payload") == {"x": [0, 1.5]})
    ok("another account can't see it", api("dashboards_list", tb)["dashboards"] == [] and api("dashboard_get", tb, id=d)["error"]["code"] == "not_found")
    api("dashboard_delete", tb, id=d); ok("or delete it", len(api("dashboards_list", ta)["dashboards"]) == 1)
    ok("a user token isn't an admin token", api("keys_list", ta, ta)["error"]["code"] == "admin_required")
    s = api("share_create", query={"keywords": ["coffee"], "geo": "Worldwide"}, notes="secret", pin="1")
    g = api("share_get", id=s["id"]); ok("share holds only the query", g["query"] == {"keywords": ["coffee"], "timeRange": "today 12-m", "geo": "", "category": 0, "searchType": "web"} and g["snapshot"] is None, g)
    ok("unknown share", api("share_get", id="A" * 12)["error"]["code"] == "share_not_found")
    sql(f"update public.forecast_shares set expires_at = now() where id = '{s['id']}'"); ok("expired share", api("share_get", id=s["id"])["error"]["code"] == "share_expired")
    sql(f"delete from public.forecast_shares where id = '{s['id']}'")

    sql(f"insert into public.forecast_sessions (token_hash, role, expires_at) values ('{hashlib.sha256(admin.encode()).hexdigest()}', 'admin', now() + interval '10 minutes')")
    fake = "fake" + secrets.token_hex(16)
    k = api("key_save", admin=admin, name="Test A", secret=fake, priority=5)
    ok("key added, masked, default and selected", k["ok"] and fake not in json.dumps(k) and k["keys"][0]["is_default"] and k["selectedId"] == k["keys"][0]["id"] and k["keys"][0]["last_four"] == fake[-4:], k)
    kid = k["keys"][0]["id"]
    ok("reveal needs admin", api("key_reveal", ta, id=kid)["error"]["code"] == "admin_required")
    ok("reveal", api("key_reveal", admin=admin, id=kid).get("secret") == fake)
    r = api("fetch_trends", admin=admin, query={"keywords": ["coffee"]}); ok("the stored key really reaches SerpApi, which rejects the fake", r["error"]["code"] == "invalid_key", r)
    k = api("keys_list", admin=admin); ok("a rejected call isn't counted", k["keys"][0]["used"] == 0 and k["keys"][0]["last_error"], k)
    k = api("key_save", admin=admin, name="Test B", secret=fake + "b"); second = next(x["id"] for x in k["keys"] if x["name"] == "Test B")
    k = api("key_default", admin=admin, id=second); ok("changing default changes the selection", k.get("selectedId") == second, k)
    ok("usage reset", api("key_reset", admin=admin, id=kid)["ok"])
    r = api("settings_set", admin=admin, paywallEnabled=True); ok("paywall on", r.get("paywallEnabled") is True, r)
    ok("failed searches don't use the free one", api("fetch_trends", query={"keywords": ["coffee"]})["error"]["code"] == "invalid_key" and api("me")["access"]["freeSearchesLeft"] == 1)
    sql(f"insert into public.forecast_trials (subject, used) values ('account:{ids[0]}', 1) on conflict (subject) do update set used = 1")
    r = api("fetch_trends", ta, query={"keywords": ["coffee"]}); ok("second search needs payment", r["error"]["code"] == "payment_required", r)
    ok("admin is exempt", api("fetch_trends", ta, admin, query={"keywords": ["coffee"]})["error"]["code"] == "invalid_key")
    r = api("trial_reset", ta); ok("override restores the allowance", r["access"]["allowed"], r)
    ok("and the next search isn't blocked", api("fetch_trends", ta, query={"keywords": ["coffee"]})["error"]["code"] == "invalid_key")
    r = api("settings_set", admin=admin, paywallEnabled=False, shareBaseURL="https://example.com"); ok("settings saved", r.get("shareBaseURL") == "https://example.com" and r["paywallEnabled"] is False, r)
    r = api("settings_set", admin=admin, shareBaseURL=""); ok("address cleared", r.get("shareBaseURL") == "", r)
    r = api("analytics", admin=admin, timeZone="America/New_York"); ok("analytics", len(r["analytics"]["periods"]) == 5, r)
    api("logout", ta, admin)
    ok("one logout revokes both", api("keys_list", admin=admin)["error"]["code"] == "admin_required" and api("dashboards_list", ta)["error"]["code"] == "session_expired" and api("me", ta)["sessionExpired"])
finally:
    quoted = ",".join(f"'{i}'" for i in ids) or "null"
    sql("select public.forecast_delete_key(id) from public.forecast_api_keys where name in ('Test A','Test B')")
    sql(f"delete from public.forecast_accounts where id in ({quoted}); delete from public.forecast_sessions where role = 'admin' and token_hash = '{hashlib.sha256(admin.encode()).hexdigest()}'; delete from public.forecast_trials where subject in ({','.join(repr('account:' + i) for i in ids) or 'null'}); delete from public.forecast_audit where created_at > now() - interval '10 minutes'")
    for r in before: sql(f"update public.forecast_settings set value = '{json.dumps(r['value'])}' where key = '{r['key']}'")
    print("left over:", sql("select (select count(*) from public.forecast_accounts) accounts, (select count(*) from public.forecast_sessions) sessions, (select count(*) from public.forecast_api_keys) keys, (select count(*) from vault.secrets where name like 'forecast_serpapi_%') secrets, (select count(*) from public.forecast_shares) shares, (select jsonb_object_agg(key, value) from public.forecast_settings) settings"))
sys.exit(bool(bad))
