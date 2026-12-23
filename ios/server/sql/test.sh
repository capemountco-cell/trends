#!/usr/bin/env bash
# Runs the schema and its rules against a throwaway local Postgres. Never point it at a real project.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; bin="$(ls -d /usr/lib/postgresql/*/bin | sort -V | tail -1)"
dir="$(mktemp -d)"; run=(); [ "$(id -u)" = 0 ] && { chown postgres "$dir"; run=(runuser -u postgres --); }
cd "$dir"
"${run[@]}" "$bin/initdb" -D "$dir/d" -A trust -U postgres >/dev/null
"${run[@]}" "$bin/pg_ctl" -D "$dir/d" -o "-k $dir -c listen_addresses=''" -l "$dir/log" -w start >/dev/null
trap '"${run[@]}" "$bin/pg_ctl" -D "$dir/d" -m immediate stop >/dev/null; rm -rf "$dir"' EXIT
q() { psql -h "$dir" -U postgres -v ON_ERROR_STOP=1 -qAt "$@"; }
is() { [ "$2" = "$3" ] && echo "ok   $1" || { echo "FAIL $1: got '$2', want '$3'"; exit 1; }; }
# Stand-ins for Supabase's roles and Vault.
q <<'S'
create role anon; create role authenticated; create role service_role bypassrls;
create schema vault;
create table vault.secrets (id uuid primary key default gen_random_uuid(), secret text, name text unique);
create view vault.decrypted_secrets as select id, name, secret as decrypted_secret from vault.secrets;
create function vault.create_secret(a text, b text) returns uuid language sql as $$ insert into vault.secrets (secret, name) values (a, b) returning id $$;
create function vault.update_secret(i uuid, a text) returns void language sql as $$ update vault.secrets set secret = a where id = i $$;
S
for f in "$here"/0*.sql; do q -1 -f "$f"; done
reserve="select coalesce(max(name),'none') from public.forecast_reserve_key(false,'{}')"
A=$(q -c "select public.forecast_save_key(null,'A','secret-aaaa',null,null,null)")
B=$(q -c "select public.forecast_save_key(null,'B','secret-bbbb',null,50,null)")
C=$(q -c "select public.forecast_save_key(null,'C','secret-cccc',null,10,null)")
is "first key becomes default" "$(q -c "select name from public.forecast_api_keys where is_default")" A
is "default is used first" "$(q -c "$reserve")" A
q -c "update public.forecast_api_keys set used=229 where id='$A'"
for i in $(seq 60); do q -c "$reserve" >>"$dir/picks" & done; wait $(jobs -p)
is "60 concurrent reservations stop at the threshold" "$(q -c "select string_agg(name||used, ' ' order by name) from public.forecast_api_keys")" "A249 B0 C40"
is "override uses the default key only" "$(q -c "select name from public.forecast_reserve_key(true,'{}')")" A
q -o /dev/null -c "select public.forecast_default_key('$B')"; is "changing default changes the pick" "$(q -c "$reserve")" B
q -o /dev/null -c "select public.forecast_save_key('$B','B2','secret-new1',null,null,null)"; is "changing the secret changes what is sent" "$(q -c "select secret from public.forecast_reserve_key(false,'{}')")" secret-new1
q -o /dev/null -c "select public.forecast_release_key('$B','limit',true)"; is "exhausted key hands over" "$(q -c "$reserve")" C
q -c "update public.forecast_api_keys set period_start = period_start - 40"; is "a new month resets usage" "$(q -c "$reserve")" B2
is "usage counted after reset" "$(q -c "select used from public.forecast_api_keys where id='$B'")" 1
q -o /dev/null -c "select public.forecast_delete_key('$B')"; is "deleting the default promotes the next" "$(q -c "select name from public.forecast_api_keys where is_default")" C
is "deleted secret is gone" "$(q -c "select count(*) from vault.secrets where secret='secret-new1'")" 0
q -c "delete from public.forecast_api_keys"
for n in 1 2 3 4 5 6 7; do q -o /dev/null -c "select public.forecast_save_key(null,'K$n','k-$n',null,$n,null)"; done
is "seven keys are used one after another, then none is left" "$(q -c "update public.forecast_settings set value='3' where key='key_threshold'" -c "do \$\$ declare r text; out text := ''; begin for i in 1..23 loop select max(name) into r from public.forecast_reserve_key(false,'{}'); out := out||coalesce(right(r,1),'-'); end loop; create temp table seen as select out; end \$\$" -c "select * from seen")" 111222333444555666777--
is "a duplicate key is noticed" "$(q -c "select public.forecast_key_exists('k-4',null), public.forecast_key_exists('new',null)")" "t|f"
is "trial: free, then blocked" "$(q -c "select public.forecast_trial_take('x',1)")$(q -c "select coalesce(public.forecast_trial_take('x',1),'-')")" free-
q -o /dev/null -c "select public.forecast_trial_refund('x','free')"; is "refund restores it" "$(q -c "select public.forecast_trial_take('x',1)")" free
is "rate limit" "$(q -c "select string_agg(public.forecast_rate_hit('b',2,86400)::text,',') from generate_series(1,3)")" "true,true,false"
q -c "insert into public.forecast_searches(keywords,keyword_count,created_at) select array['a','b'],2,now()-(i||' days')::interval from generate_series(0,1499) i"
is "analytics cover every row" "$(q -c "select x->>'searches'||'/'||(x->>'keywords') from jsonb_array_elements(public.forecast_analytics('America/New_York')->'periods') x where x->>'name'='All Time'")" 1500/3000
is "today and yesterday" "$(q -c "select string_agg(x->>'searches','') from jsonb_array_elements(public.forecast_analytics('UTC')->'periods') with ordinality t(x,o) where o<3")" 11
for r in anon authenticated; do
  is "$r cannot read any table" "$(q -c "select count(*) from pg_tables where tablename like 'forecast\_%' and has_table_privilege('$r', 'public.'||tablename, 'select,insert,update,delete')")" 0
  is "$r cannot call any function" "$(q -c "select count(*) from pg_proc where proname like 'forecast\_%' and has_function_privilege('$r', oid, 'execute')")" 0
done
is "RLS is on everywhere" "$(q -c "select count(*) from pg_tables where tablename like 'forecast\_%' and not rowsecurity")" 0
