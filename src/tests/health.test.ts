/// <reference types="jest" />
import request from 'supertest';

jest.mock('../config/prisma', () => ({
  __esModule: true,
  default: {
    $queryRaw: jest.fn(),
  },
}));

import app from '../server';
import prisma from '../config/prisma';
import { isDatabaseReachable } from '../services/healthService';

const queryRaw = prisma.$queryRaw as unknown as jest.Mock;

let consoleError: jest.SpyInstance;
let consoleLog: jest.SpyInstance;

beforeEach(() => {
  consoleError = jest.spyOn(console, 'error').mockImplementation(() => undefined);
  consoleLog = jest.spyOn(console, 'log').mockImplementation(() => undefined);
});

afterEach(async () => {
  // Leave the module's "last check" state as healthy for the next test.
  queryRaw.mockResolvedValue([{ '?column?': 1 }]);
  await isDatabaseReachable();
  consoleError.mockRestore();
  consoleLog.mockRestore();
});

describe('GET /api/health (liveness)', () => {
  it('returns 200 without touching the database', async () => {
    queryRaw.mockRejectedValue(new Error('connection refused'));

    const res = await request(app).get('/api/health');

    expect(res.statusCode).toEqual(200);
    expect(res.body).toHaveProperty('status', 'active');
    expect(queryRaw).not.toHaveBeenCalled();
  });
});

describe('GET /api/health/ready (readiness)', () => {
  it('returns 200 when the database answers', async () => {
    queryRaw.mockResolvedValue([{ '?column?': 1 }]);

    const res = await request(app).get('/api/health/ready');

    expect(res.statusCode).toEqual(200);
    expect(res.body).toEqual({ status: 'ready', database: 'ok' });
    expect(queryRaw).toHaveBeenCalledTimes(1);
  });

  it('returns 503 without error details when the database is down', async () => {
    queryRaw.mockRejectedValue(
      new Error('Authentication failed against database server at `postgres`'),
    );

    const res = await request(app).get('/api/health/ready');

    expect(res.statusCode).toEqual(503);
    expect(res.body).toEqual({ status: 'unhealthy', database: 'unreachable' });
    expect(res.text).not.toMatch(/Authentication|postgres/);
  });
});

describe('isDatabaseReachable', () => {
  it('gives up when the database does not answer in time', async () => {
    queryRaw.mockReturnValue(new Promise(() => undefined));

    await expect(isDatabaseReachable(20)).resolves.toBe(false);
  });

  it('logs a failure once when it starts and once when it clears', async () => {
    queryRaw.mockRejectedValue(new Error('connection refused'));
    await isDatabaseReachable();
    await isDatabaseReachable();
    await isDatabaseReachable();

    expect(consoleError).toHaveBeenCalledTimes(1);

    queryRaw.mockResolvedValue([{ '?column?': 1 }]);
    await isDatabaseReachable();
    await isDatabaseReachable();

    expect(consoleLog).toHaveBeenCalledTimes(1);
    expect(consoleLog).toHaveBeenCalledWith('Health check: database reachable again');
  });
});
