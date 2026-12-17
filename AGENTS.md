# Runproof — build contract for agents

Runproof is a searchable catalog of AI skills, MCP servers and plugins that are **actually smoke-tested** (last-tested date, tested version, tool list, permission flags, known gaps, install config for Claude / Cursor / OpenCode / ChatGPT), plus an **AI generator** that produces a working starter skill or MCP server repo (zip download) for the user's task. Pro is $19/mo (saved stack, re-test alerts, unlimited generation).

- Production domain: **https://xcloudxd.fun** (never hardcode *.vercel.app). Local: http://localhost:3000.
- Stack: Next.js 16.5 App Router, React 19, TypeScript strict, Tailwind CSS 4 (`@tailwindcss/postcss`, CSS-first `@theme`), lucide-react, fflate, zod 4, stripe, vitest 5, playwright. No new dependencies without a strong reason (ask via report; do not edit package.json concurrently).
- Working dir: `C:\Users\Xcloud\Desktop\New folder`. **Do NOT run git commands** (the lead commits/pushes). Do not touch files outside your ownership list. Do not edit `.env.local`, `AGENTS.md`, `package.json`, `tsconfig.json`, `next.config.ts`, `postcss.config.mjs`, `supabase/**`, `.github/**` unless listed as yours.

## Hard rules
- **No Supabase service_role key exists.** All DB access is `rpc(fn, args)` from `src/lib/supabase.ts` (anon key). Direct `.from()` table access is revoked and returns 404 — never use it.
- Exact RPC signatures: read `supabase/migrations/0001_init.sql` and `supabase/migrations/0002_hardening.sql`. Tables live in schema `runproof`, functions in `public` (callable via PostgREST rpc).
- Server-only secrets (RPC_SECRET, STRIPE_SECRET_KEY, STRIPE_WEBHOOK_SECRET, GEMINI_API_KEY, ADMIN_SECRET, CRON_SECRET, SMOKE_CALLBACK_TOKEN, GITHUB_TOKEN) must never be imported into client components. Only `NEXT_PUBLIC_*` reach the browser.
- Next.js 16: `params` and `searchParams` are **Promises** in pages/route handlers (`const { slug } = await params`); `cookies()` is async. Route handlers: `export async function GET(req: NextRequest, ctx: { params: Promise<{ id: string }> })`.
- Identity: visitor token = 32-byte random hex in httpOnly cookie `rp_vid`; DB stores sha256(token) (`visitor_hash`). Pro cookie = `rp_pro`. No user accounts, no passwords.
- Tables use snake_case columns; RPC `search_entries` returns full entry rows (`src/lib/types.ts` `Entry`).
- Never execute untrusted third-party code in the Next.js app or on Vercel. Smoke tests run only via `scripts/smoke.ts` locally and GitHub Actions.

## Shared modules already on disk (do not edit)
- `src/lib/supabase.ts`: `rpc<T>(fn, args)`, `isUuid(s)`.
- `src/lib/types.ts`: `Entry`, `Category`, `CatalogStats`, `PermissionId`, `ALL_PERMISSIONS`, `PERMISSION_META`, `KIND_LABEL`, `TEST_STATUS_LABEL`.

## Module contracts (owner implements, others import)
`src/lib/visitor.ts` (platform):
- `VISITOR_COOKIE = "rp_vid"`, `PRO_COOKIE = "rp_pro"`
- `hashToken(token: string): string` (sha256 hex, node:crypto)
- `getVisitorToken(): Promise<string | null>` (read-only, for server components)
- `ensureVisitor(): Promise<string>` (route handlers / server actions only: create + set cookie if missing)
`src/lib/pro.ts` (platform):
- `isPro(): Promise<boolean>` (reads rp_pro cookie, calls rpc `entitlement` with `{ p_token }`; true only when result === 'pro')
- `setProCookie(token: string): Promise<void>`, `clearProCookie(): Promise<void>`
`src/lib/quota.ts` (platform):
- `type QuotaInfo = { plan: 'free' | 'pro'; used: number; limit: number; remaining: number; resetsAt: string }`
- `getQuotaInfo(visitorToken: string | null): Promise<QuotaInfo>` (free limit 3/month, pro 100/day; `used` for free = `count_generations(p_token, monthStart)`, for pro = count today)
- `class QuotaExceededError extends Error { code: 'monthly' | 'daily'; info: QuotaInfo }`
- `checkQuota(visitorToken: string, ip: string): Promise<QuotaInfo>` — throws `QuotaExceededError`. Daily per-IP cap via rpc `bump_rate({ p_key: 'gen:YYYY-MM-DD:'+ip, p_window_seconds: 86400 })` (free > 10/day, pro > 100/day). `create_generation` RPC itself may also enforce; handle its error text containing 'quota' as QuotaExceededError.
`src/lib/permissions.ts` (data):
- `type DetectedPermission = { id: PermissionId; evidence: string }`
- `detectPermissions(input: { readme?: string; packageJson?: Record<string, unknown> | null; pyproject?: string | null; files?: { path: string; content: string }[] }): DetectedPermission[]` — grep rules for network/secrets/filesystem-read/filesystem-write/shell-exec/browser/billing/data-delete. Pure, no I/O, unit-testable.
- `src/lib/gemini.ts` (generator): `isGeminiConfigured(): boolean`, `generateSpecJson(prompt: { system: string; user: string }): Promise<string | null>` (Gemini 2.5 Flash JSON mode, 20s timeout, 2 retries; null on any failure so caller falls back).
`src/lib/admin.ts` (ops): `isAdmin(): Promise<boolean>` (cookie `rp_admin` compared to `ADMIN_SECRET`, set via POST `/admin/unlock` handled in admin page or route). Keep simple.

## File ownership (wave 1)
- **frontend**: `src/app/globals.css`, `src/app/layout.tsx`, `src/app/page.tsx`, `src/app/not-found.tsx`, `src/app/error.tsx`, `src/app/loading.tsx`, `src/components/**`, `src/app/search/page.tsx`, `src/app/api/search/route.ts`, `src/app/e/[slug]/page.tsx`, `src/app/e/[slug]/opengraph-image.tsx`, `src/app/categories/page.tsx`, `src/app/c/[slug]/page.tsx`, `src/lib/search.ts`, `src/lib/seo.ts`, `src/app/sitemap.ts`, `src/app/robots.ts`, `src/app/api/entries/route.ts` (optional JSON API).
- **generator**: `src/lib/gemini.ts`, `src/lib/generator.ts`, `src/lib/templates/**`, `src/app/generate/page.tsx`, `src/app/generate/[id]/page.tsx`, `src/app/api/generate/route.ts`, `src/app/api/generate/[id]/download/route.ts`, `scripts/verify-templates.ts`, `templates-src/**` if you keep raw template sources outside src (your choice; `templates-out/` is gitignored).
- **platform**: `src/lib/visitor.ts`, `src/lib/pro.ts`, `src/lib/quota.ts`, `src/lib/stripe.ts`, `src/lib/rate-limit.ts`, `src/app/api/stripe/checkout/route.ts`, `src/app/api/stripe/webhook/route.ts`, `src/app/api/stripe/portal/route.ts`, `src/app/pricing/page.tsx`, `src/app/welcome/page.tsx`, `src/app/stack/page.tsx`, `src/app/api/stack/route.ts`, `src/app/api/quota/route.ts`.
- **data**: `scripts/discover.ts`, `scripts/enrich.ts`, `scripts/seed.ts`, `scripts/lib/**`, `src/lib/permissions.ts`, `data/curated-categories.json` (or .ts under scripts/lib), `docs/SEEDING.md`.
- **ops**: `scripts/smoke.ts`, `src/lib/smoke.ts`, `src/app/api/smoke/callback/route.ts`, `src/app/api/report/route.ts`, `src/app/api/health/route.ts`, `src/app/api/cron/retest-alerts/route.ts`, `src/app/admin/review/page.tsx`, `src/app/admin/reports/page.tsx`, `src/app/admin/unlock/route.ts`, `src/lib/admin.ts`, `.github/workflows/smoke.yml`, `docs/SMOKE.md`.
- **lead (me)**: everything else (`src/lib/supabase.ts`, `src/lib/types.ts`, configs, `config/**`, tests configs, deploy, stripe product creation, env).

## Design direction (frontend, generator pages, pricing/stack pages)
Dark-first developer tool aesthetic, not a generic SaaS template: near-black warm background, hairline borders, one sharp accent (amber/lime), monospace for versions/slugs/dates, clear test-status badges (green pass / amber partial / red fail / grey untested), permission chips with severity colors. Landing page must immediately show the promise: "Skills and MCP servers that are proven to run." with search box, live stats (entries, tested, last tested), categories grid, recent tests, how it works, CTA to generator. Mobile responsive, keyboard accessible, focus rings, prefers-reduced-motion respected. Use only own Tailwind components + lucide-react icons.

## Testing your own work
Run `npx tsc --noEmit` for your files (ignore errors in files you don't own) and `npm run build` only if coordinated — prefer `npx tsc --noEmit`. If you add pure logic, add vitest tests under `tests/unit/<area>.test.ts` (config comes from lead later; plain `describe/it/expect` from `vitest`).
