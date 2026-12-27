import { ZodError } from "zod";
import env from "../config/config.js";
import { logger } from "../config/logger.js";
import { ApiError } from "../utils/ApiError.js";

export function errorHandler(error, req, res, _next) {
  let statusCode = error.statusCode || 500;

  let message = error.message || "internal server error";

  let details = error.details || undefined;

  // handle validation errors
  if (error instanceof ZodError) {
    statusCode = 400;

    message = "request validation failed";

    details = error.issues.map((issue) => ({
      path: issue.path.join("."),
      message: issue.message,
    }));
  } else if (!(error instanceof ApiError) && statusCode === 500) {
    message = "internal server error";
  }

  // log application errors
  const log =
    statusCode >= 500 ? logger.error.bind(logger) : logger.warn.bind(logger);

  log(
    {
      err: error,
      requestId: req.requestId || req.id,
      statusCode,
    },
    message,
  );

  res.status(statusCode).json({
    success: false,

    error: {
      message,

      ...(details ? { details } : {}),

      ...(env.NODE_ENV !== "production" && statusCode >= 500
        ? { stack: error.stack }
        : {}),
    },

    requestId: req.requestId || req.id || null,
  });
}
