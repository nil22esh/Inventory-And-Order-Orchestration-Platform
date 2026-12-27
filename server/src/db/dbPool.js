import pg, { Pool } from "pg";
import env from "../config/config.js";
import { logger } from "../config/logger.js";

// initialize postgres connection pool with environment-based configuration
export const pool = new Pool({
  connectionString: env.DATABASE_URL,

  // configure maximum number of simultaneous database connections
  max: env.DB_POOL_MAX,

  // close idle connections after the specified duration
  idleTimeoutMillis: env.DB_IDLE_TIMEOUT_MS,

  // set maximum time to wait for a database connection
  connectionTimeoutMillis: env.DB_CONNECTION_TIMEOUT_MS,

  // identify the application in postgres connection statistics
  application_name: "inventory-platform-api",
});

// handle unexpected errors from idle database clients
pool.on("error", (error) => {
  logger.error({ err: error }, "unexpected idle database client error");
});

// check database connectivity using a lightweight query
export async function checkDatabaseConnection() {
  const result = await pool.query("SELECT 1 AS database_ok");

  return result.rows[0].database_ok === 1;
}

// gracefully close all database connections in the pool
export async function closeDatabasePool() {
  await pool.end();
}
