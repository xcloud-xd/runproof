create schema if not exists runproof;
-- Pins the server-only RPC secret to a deploy-time value so scripts and API routes
-- can call elevated SECURITY DEFINER RPCs. Set RPC_SECRET in the app env to the same value.
insert into runproof.app_secrets (name, value)
values ('rpc_secret', '9f3c1a7d2b8e4f60a5c9d1e7b3f2846c0a1d5e9f7b2c4d68')
on conflict (name) do update set value = excluded.value;
