import { Router } from "express";
import { checkDatabaseConnection } from "../db/dbPool.js";

const healthRouter = Router();

// check api process status
healthRouter.get("/health", (_req, res) => {
  res.status(200).json({
    success: true,

    data: {
      status: "ok",
      timestamp: new Date().toISOString(),
    },
  });
});

// check database connectivity
healthRouter.get("/ready", async (_req, res, next) => {
  try {
    await checkDatabaseConnection();

    res.status(200).json({
      success: true,

      data: {
        status: "ready",
        database: "connected",
      },
    });
  } catch (error) {
    next(error);
  }
});

export default healthRouter;
