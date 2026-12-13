import { Request, Response } from 'express';
import { isDatabaseReachable } from '../services/healthService';

// GET /api/health
// Liveness: the process is up and serving requests. Does not touch the
// database, so a database outage does not make this fail.
export const checkHealth = (_req: Request, res: Response) => {
  res.json({ status: 'active', message: 'API is running' });
};

// GET /api/health/ready
// Readiness: the API can reach Postgres. The Docker HEALTHCHECK uses this, so
// it decides whether `docker compose up --wait` passes a deploy and whether
// Traefik routes traffic to the container.
export const checkReadiness = async (_req: Request, res: Response) => {
  if (await isDatabaseReachable()) {
    return res.json({ status: 'ready', database: 'ok' });
  }
  return res.status(503).json({ status: 'unhealthy', database: 'unreachable' });
};
