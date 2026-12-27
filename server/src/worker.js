import "dotenv/config";
import { checkDatabaseConnection, closeDatabasePool } from "./db/pool.js";
import { logger } from "./config/logger.js";

// initialize background worker
async function startWorker() {
  await checkDatabaseConnection();

  logger.info(
    "worker process started; job registration will be added with worker modules",
  );

  // register pg-boss queues and scheduled jobs here later
}

// gracefully stop the worker
async function shutdown(signal) {
  logger.info({ signal }, "worker shutdown started");

  await closeDatabasePool();

  process.exit(0);
}

process.on("SIGTERM", () => shutdown("SIGTERM"));

process.on("SIGINT", () => shutdown("SIGINT"));

startWorker().catch((error) => {
  logger.fatal({ err: error }, "worker failed to start");

  process.exit(1);
});
