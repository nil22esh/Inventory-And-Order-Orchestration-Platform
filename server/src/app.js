import express from "express";
import cors from "cors";
import helmet from "helmet";
import env from "./config/config.js";
import { requestLogger } from "./middleware/requestLogger.js";
import healthRouter from "./routes/health.routes.js";
import { notFound } from "./middleware/notFound.js";
import { errorHandler } from "./middleware/errorHandler.js";

const app = express();

// enable cors for cross-origin requests
app.use(
  cors({
    origin: env.CLIENT_URL,
    credentials: true,
  }),
);

// set secure http headers
app.use(helmet());

// log incoming requests and outgoing responses
app.use(requestLogger);

// parse incoming json and url-encoded data
app.use(express.json({ limit: "1mb" }));
app.use(express.urlencoded({ extended: true, limit: "1mb" }));

// check if the application is running
app.get("/", (req, res) => {
  res.send("application working");
});

// register health routes
app.use("/", healthRouter);

// handle unknown routes and application errors
app.use(notFound);
app.use(errorHandler);

export default app;
