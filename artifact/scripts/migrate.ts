import { migrate } from "drizzle-orm/postgres-js/migrator";

import { closeDb, db } from "../lib/db";

try {
  await migrate(db, { migrationsFolder: "./drizzle" });
} finally {
  await closeDb();
}
