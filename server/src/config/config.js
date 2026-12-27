import { z } from "zod";
import dotenv from "dotenv";
dotenv.config();

// validate and centralize environment variables with zod
const envSchema = z.object({
  NODE_ENV: z
    .enum(["development", "test", "production"])
    .default("development"),

  PORT: z.coerce.number().int().positive().default(8080),

  CLIENT_URL: z.string().url().default("http://localhost:5173"),

  LOG_LEVEL: z
    .enum(["fatal", "error", "warn", "info", "debug", "trace", "silent"])
    .default("debug"),

  DATABASE_URL: z.string().min(1, "DATABASE_URL is required"),

  DB_POOL_MAX: z.coerce.number().int().positive().default(10),

  DB_IDLE_TIMEOUT_MS: z.coerce.number().int().positive().default(30000),

  DB_CONNECTION_TIMEOUT_MS: z.coerce.number().int().positive().default(5000),

  SESSION_SECRET: z.string().min(32),
});

const parsed = envSchema.safeParse(process.env);

if (!parsed.success) {
  const details = parsed.error.issues
    .map((issue) => `${issue.path.join(".")}: ${issue.message}`)
    .join("\n");

  throw new Error(`Invalid environment configuration:\n${details}`);
}

const env = Object.freeze(parsed.data);

export default env;
