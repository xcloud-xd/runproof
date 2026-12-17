-- The app server uses the anon key, so every RPC it calls needs an anon EXECUTE grant.
-- These functions self-gate on assert_rpc_secret(p_secret); the secret lives only in server env (RPC_SECRET).
grant execute on function
  public.record_test(text, text, text, text, text, int, jsonb, text),
  public.issue_pro_token(text, text, text, text, text, timestamptz, text),
  public.set_subscriber_status(text, text, text, timestamptz),
  public.upsert_category(text, text, text, text, int),
  public.upsert_entry(text, jsonb),
  public.admin_list_reports(text, text, int),
  public.resolve_report(text, uuid, text, text),
  public.admin_hide_entry(text, text, text),
  public.prune_rate_limits(int)
to anon, authenticated;
