import pinoHttp from "pino-http";
import { randomUUID } from "node:crypto";
import { logger } from "../config/logger.js";

export const requestLogger = pinoHttp({
  logger,

  genReqId: (req, res) => {
    const id = req.headers["x-request-id"] || randomUUID();

    res.setHeader("x-request-id", id);

    return id;
  },

  redact: ["req.headers.authorization", "req.headers.cookie"],

  customLogLevel: (_req, res, error) => {
    if (error || res.statusCode >= 500) return "error";

    if (res.statusCode >= 400) return "warn";

    return "info";
  },
});
