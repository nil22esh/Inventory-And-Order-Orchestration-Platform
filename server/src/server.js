import dotenv from "dotenv";
import app from "./app.js";
import { logger } from "./config/logger.js";
import { closeDatabasePool } from "./db/dbPool.js";
import env from "./config/config.js";

// load environment variables
dotenv.config();

// start the api server
const server = app.listen(env.PORT, () => {
  logger.info(
    {
      port: env.PORT,
      environment: env.NODE_ENV,
    },
    "api server started",
  );
});

let isShuttingDown = false;

// gracefully close active connections
async function shutdown(signal) {
  if (isShuttingDown) return;

  isShuttingDown = true;

  logger.info({ signal }, "graceful shutdown started");

  server.close(async (serverError) => {
    if (serverError) {
      logger.error({ err: serverError }, "http server close failed");
    }

    try {
      await closeDatabasePool();

      logger.info("database pool closed");

      process.exit(serverError ? 1 : 0);
    } catch (error) {
      logger.error({ err: error }, "shutdown failed");

      process.exit(1);
    }
  });

  setTimeout(() => {
    logger.error("shutdown timed out");

    process.exit(1);
  }, 10000).unref();
}

process.on("SIGTERM", () => shutdown("SIGTERM"));

process.on("SIGINT", () => shutdown("SIGINT"));
