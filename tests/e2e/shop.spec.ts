import { test, expect } from '@playwright/test';

// The commit the pipeline expects to be running. Empty when run by hand.
const expectedSha = (process.env.EXPECTED_SHA || '').trim();

test('the shop page loads and says where it is running', async ({ page }) => {
  await page.goto('/');

  await expect(page.getByTestId('env-banner')).toBeVisible();
  await expect(page.getByRole('heading', { name: 'Corner Coffee' })).toBeVisible();
  await expect(page.getByTestId('menu').getByRole('listitem')).toHaveCount(4);

  if (expectedSha) {
    await expect(page.getByTestId('fact-commit')).toHaveText(expectedSha.slice(0, 7));
  }
});

test('a customer can place an order', async ({ page }) => {
  await page.goto('/');

  const orderNow = page.getByRole('button', { name: 'Order now' });
  await expect(orderNow, 'the Order now button must be on the page').toBeVisible();

  await orderNow.click();
  await expect(page.getByTestId('order-confirmation')).toBeVisible();
  await expect(page.getByTestId('order-confirmation')).toHaveText('Thanks. Your order is in.');
});
