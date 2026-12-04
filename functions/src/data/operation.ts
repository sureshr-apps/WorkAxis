import type { Actor } from "../auth/roles";
import type { SqlExecutor } from "../db/executor";
import type { Notifier } from "../notifications/push";

/** What every data operation receives. The actor is resolved from SQL. */
export interface OperationContext {
  db: SqlExecutor;
  actor: Actor;
  /** Sends push notifications after an action; absent when pushes are not wired (tests). */
  notifier?: Notifier;
  /** Reads the current organization policy from its authoritative settings document. */
  requireEmployeeAssetAcknowledgement: (
    organizationId: string,
  ) => Promise<boolean>;
}

/**
 * One named read or write the app may request through the `dataOp` callable.
 *
 * Contract: each operation owns its own authorization (replacing the old
 * connector `@auth`/`@check` rules), validates its variables, and returns
 * JSON-serialisable data. Optional variables arrive omitted, never null.
 */
export type DataOperation = (
  ctx: OperationContext,
  vars: Record<string, unknown>,
) => Promise<unknown>;

export type OperationRegistry = Record<string, DataOperation>;
