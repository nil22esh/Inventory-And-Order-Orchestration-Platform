import { pool } from "./pool.js";

// execute database operations inside a transaction
export async function withTransaction(callback, { orgId } = {}) {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    // set tenant context for row-level security
    if (orgId) {
      await client.query("SELECT set_config('app.org_id', $1, true)", [orgId]);
    }
    const result = await callback(client);
    await client.query("COMMIT");
    return result;
  } catch (error) {
    await client.query("ROLLBACK");
    throw error;
  } finally {
    client.release();
  }
}
