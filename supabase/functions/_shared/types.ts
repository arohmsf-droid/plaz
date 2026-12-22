// =============================================================================
// Shared structural types for PLAZ Edge Function handlers (Deno + Vitest safe).
// Zero external imports so handlers can be unit-tested directly under Node.js.
// =============================================================================

export interface QueryResult<T = unknown> {
  data: T | null;
  error: { message: string; code?: string } | null;
  count?: number | null;
}

export interface QueryBuilder {
  select(columns?: string, options?: { count?: 'exact' | 'planned' | 'estimated'; head?: boolean }): QueryBuilder;
  insert(values: unknown): QueryBuilder;
  update(values: unknown): QueryBuilder;
  eq(column: string, value: unknown): QueryBuilder;
  in(column: string, values: unknown[]): QueryBuilder;
  lte(column: string, value: unknown): QueryBuilder;
  limit(count: number): QueryBuilder;
  single(): Promise<QueryResult<Record<string, unknown>>>;
  then<TResult1 = QueryResult<Record<string, unknown>[]>, TResult2 = never>(
    onfulfilled?: ((value: QueryResult<Record<string, unknown>[]>) => TResult1 | PromiseLike<TResult1>) | null,
    onrejected?: ((reason: unknown) => TResult2 | PromiseLike<TResult2>) | null,
  ): Promise<TResult1 | TResult2>;
}

export interface AdminClientLike {
  rpc(fn: string, args?: Record<string, unknown>): Promise<QueryResult<unknown>>;
  from(table: string): QueryBuilder;
  storage: {
    from(bucket: string): {
      remove(paths: string[]): Promise<{ data: unknown; error: { message: string } | null }>;
    };
  };
}

export interface CronOrAdminAuthResult {
  authorized: boolean;
  mode: 'cron' | 'admin' | null;
  actorId: string | null;
}

export interface BackgroundJobRow {
  id: string;
  job_type: string;
  payload_json: Record<string, unknown>;
  status: string;
  attempts: number;
  max_attempts: number;
  dedup_key?: string | null;
  locked_by?: string | null;
  lease_expires_at?: string | null;
  last_error?: string | null;
  scheduled_for?: string;
}

export type EnvReader = (key: string) => string | undefined;
