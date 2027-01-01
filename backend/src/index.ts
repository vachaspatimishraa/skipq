import { assertProductionSafety, config } from './config.js';
import { logger } from './logger.js';
import { buildServer } from './server.js';
import { pgStore } from './store/postgres-store.js';

async function start() {
  assertProductionSafety();
  const app = await buildServer({ enableRateLimit: true });

  const shutdown = async (signal: string) => {
    logger.info({ signal }, 'Shutting down gracefully...');
    try {
      await app.close();
      await pgStore.close();
    } finally {
      process.exit(0);
    }
  };

  process.on('SIGTERM', () => void shutdown('SIGTERM'));
  process.on('SIGINT', () => void shutdown('SIGINT'));

  await app.listen({ port: config.PORT, host: config.HOST });
  logger.info(
    { port: config.PORT, host: config.HOST, env: config.NODE_ENV, postgres: pgStore.isEnabled },
    'SkipQ API server started'
  );
}

start().catch((err) => {
  logger.error({ err }, 'Fatal server startup error');
  process.exit(1);
});
