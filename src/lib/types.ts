// Shapes returned by the SECURITY DEFINER RPCs. Columns are snake_case (straight from Postgres).

export type EntryKind = "skill" | "mcp_server" | "plugin";
export type PackageRegistry = "npm" | "pypi";
export type TestStatus = "untested" | "pass" | "partial" | "fail" | "blocked";

export type PermissionId =
  | "network"
  | "secrets"
  | "filesystem-read"
  | "filesystem-write"
  | "shell-exec"
  | "browser"
  | "billing"
  | "data-delete";

export interface Entry {
  id: string;
  slug: string;
  kind: EntryKind;
  category_slug: string | null;
  name: string;
  vendor: string | null;
  summary: string;
  repo_url: string | null;
  homepage_url: string | null;
  package_name: string | null;
  package_registry: PackageRegistry | null;
  remote_url: string | null;
  license_spdx: string | null;
  stars: number | null;
  last_commit_at: string | null;
  archived: boolean;
  permissions: PermissionId[] | string[];
  permissions_source?: string | null;
  clients: string[] | null;
  install_configs: Record<string, unknown> | null;
  known_gaps: string[] | null;
  test_status: TestStatus;
  tested_at: string | null;
  tested_version: string | null;
  test_duration_ms: number | null;
  tool_count: number | null;
  tools: { name: string; description?: string }[] | null;
  verified: boolean;
  source: string | null;
  source_id: string | null;
  quality_score?: number;
  replaces_slug?: string | null;
  readme_excerpt?: string | null;
  created_at: string;
  updated_at: string;
}

export interface Category {
  slug: string;
  name: string;
  blurb: string;
  entry_count?: number;
  sort?: number;
}

export interface CatalogStats {
  entries: number;
  tested: number;
  tested_30d: number;
  categories: number;
  last_test: string | null;
}

export const KIND_LABEL: Record<EntryKind, string> = {
  skill: "Skill",
  mcp_server: "MCP server",
  plugin: "Plugin",
};

export const TEST_STATUS_LABEL: Record<TestStatus, string> = {
  pass: "Passed smoke test",
  partial: "Partial pass",
  fail: "Failed smoke test",
  blocked: "Blocked",
  untested: "Not tested yet",
};

export const PERMISSION_META: Record<PermissionId, { label: string; description: string; severity: "low" | "medium" | "high" }> = {
  network: { label: "Network", description: "Makes outbound HTTP requests.", severity: "medium" },
  secrets: { label: "Secrets", description: "Reads API keys or other credentials from the environment.", severity: "medium" },
  "filesystem-read": { label: "Reads files", description: "Reads files on the host machine.", severity: "low" },
  "filesystem-write": { label: "Writes files", description: "Creates or modifies files on the host machine.", severity: "high" },
  "shell-exec": { label: "Shell exec", description: "Runs shell commands on the host machine.", severity: "high" },
  browser: { label: "Browser", description: "Drives a browser session.", severity: "medium" },
  billing: { label: "Billing", description: "Talks to payment or billing APIs.", severity: "high" },
  "data-delete": { label: "Deletes data", description: "Deletes files, tables or remote records.", severity: "high" },
};

export const ALL_PERMISSIONS = Object.keys(PERMISSION_META) as PermissionId[];
