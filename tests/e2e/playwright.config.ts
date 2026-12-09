import { defineConfig, devices } from '@playwright/test';

// BASE_URL is where the shop answers. Inside the cluster Testkube sets it to the
// dev service. On a laptop it defaults to a locally started server.
export default defineConfig({
  testDir: '.',
  timeout: 20_000,
  expect: { timeout: 5_000 },
  retries: 0,
  reporter: [
    ['list'],
    ['junit', { outputFile: 'results/junit.xml' }],
    ['html', { open: 'never', outputFolder: 'playwright-report' }],
  ],
  use: {
    baseURL: process.env.BASE_URL || 'http://localhost:8080',
    // Keep a picture of every test, pass or fail, so a failed run shows what the customer saw.
    screenshot: { mode: 'on', fullPage: true },
    video: 'off',
    trace: 'off',
  },
  projects: [{ name: 'chromium', use: { ...devices['Desktop Chrome'] } }],
});
