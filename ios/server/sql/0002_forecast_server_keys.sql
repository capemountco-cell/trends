-- Lets several SerpApi keys be supplied as server secrets (FORECAST_SERPAPI_KEY_1, _2, …), each enrolled once.
create unique index forecast_api_keys_env on public.forecast_api_keys (env_name) where env_name is not null;
insert into public.forecast_settings (key, value) values ('ignored_server_keys', '[]') on conflict do nothing;

-- The same key twice would look like twice the searches.
create function public.forecast_key_exists(p_secret text, p_except uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.forecast_api_keys k join vault.decrypted_secrets v on v.id = k.secret_id
    where v.decrypted_secret = p_secret and k.id is distinct from p_except)
$$;
revoke all on function public.forecast_key_exists(text, uuid) from public, anon, authenticated;
grant execute on function public.forecast_key_exists(text, uuid) to service_role;
