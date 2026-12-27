import { ApiError } from "../utils/ApiError.js";

export function notFound(req, _res, next) {
  next(new ApiError(404, `route not found: ${req.method} ${req.originalUrl}`));
}
