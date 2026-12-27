import pino from "pino";
import env from "./config.js";

// initialize structured logger with environment-based configuration
export const logger = pino({
  // set the minimum log level
  level: env.LOG_LEVEL,

  // hide sensitive information from log output
  redact: {
    paths: [
      "req.headers.authorization",
      "req.headers.cookie",
      "password",
      "password_hash",
      "token",
      "secret",
    ],
    censor: "[REDACTED]",
  },

  // attach common metadata to every log entry
  base: {
    service: "inventory-platform-api",
    environment: env.NODE_ENV,
  },
});
