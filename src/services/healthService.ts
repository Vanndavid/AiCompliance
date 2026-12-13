import prisma from '../config/prisma';

export const DATABASE_CHECK_TIMEOUT_MS = 2000;

// Last result, so a failure is logged once when it starts and once when it
// clears, not every few seconds while the Docker HEALTHCHECK keeps polling.
let lastCheckSucceeded = true;

// Runs SELECT 1 and resolves to whether it finished within timeoutMs. Never
// throws: the reason for a failure is logged here and kept out of responses.
export const isDatabaseReachable = async (
  timeoutMs: number = DATABASE_CHECK_TIMEOUT_MS,
): Promise<boolean> => {
  let timer: NodeJS.Timeout | undefined;
  const timeout = new Promise<never>((_resolve, reject) => {
    timer = setTimeout(
      () => reject(new Error(`database did not answer within ${timeoutMs}ms`)),
      timeoutMs,
    );
  });

  try {
    await Promise.race([prisma.$queryRaw`SELECT 1`, timeout]);
    if (!lastCheckSucceeded) {
      console.log('Health check: database reachable again');
    }
    lastCheckSucceeded = true;
    return true;
  } catch (error) {
    if (lastCheckSucceeded) {
      console.error('Health check: database unreachable:', error);
    }
    lastCheckSucceeded = false;
    return false;
  } finally {
    clearTimeout(timer);
  }
};
