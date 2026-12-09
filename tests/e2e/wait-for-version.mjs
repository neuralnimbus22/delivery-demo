// Wait until the shop at BASE_URL runs the commit in EXPECTED_SHA.
//
// The test gate starts as soon as the image is built, but the deploy takes a few
// more seconds. This step holds the test back until the new build is really the
// one answering, and prints what it sees while it waits.

const baseUrl = (process.env.BASE_URL || 'http://localhost:8080').replace(/\/$/, '');
const expected = (process.env.EXPECTED_SHA || '').trim().toLowerCase();
const timeoutSeconds = Number(process.env.WAIT_TIMEOUT_SECONDS || 180);
const pauseMs = 2000;

if (!expected) {
  console.log('No expected commit was given. Testing whatever is running now.');
  process.exit(0);
}

const short = expected.slice(0, 7);
const started = Date.now();

function describe(running) {
  const pr = running.pr ? ` from PR #${running.pr}` : '';
  return `${running.environment} runs ${running.shortCommit}${pr}`;
}

for (;;) {
  let state;
  try {
    const response = await fetch(`${baseUrl}/version`, { cache: 'no-store', signal: AbortSignal.timeout(5000) });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const running = await response.json();
    const commit = String(running.commit || '').toLowerCase();
    if (commit && (commit === expected || commit.startsWith(expected) || expected.startsWith(commit))) {
      console.log(`Ready: ${describe(running)}.`);
      process.exit(0);
    }
    state = describe(running);
  } catch (error) {
    const reason = (error.cause && error.cause.code) || error.message;
    state = `no answer from ${baseUrl} (${reason})`;
  }

  const waited = Math.round((Date.now() - started) / 1000);
  if (waited >= timeoutSeconds) {
    console.error(`FAIL: after ${waited}s the app still does not run commit ${short}. Last seen: ${state}.`);
    process.exit(1);
  }
  console.log(`Waiting for commit ${short}: ${state} (${waited}s)`);
  await new Promise((resolve) => setTimeout(resolve, pauseMs));
}
