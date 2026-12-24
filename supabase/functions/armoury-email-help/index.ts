// Public, static fallback for users who open an email action in a browser.
// Never echo a query string or handle a session. Verification belongs in the app.
const help = [
  'Armoury | Return to the Android app',
  '',
  'If you opened an invitation, try signing in with your invited email address.',
  'Approval is required before you can view inventory.',
  '',
  'For sign-in or password reset, request a fresh email in Armoury.',
  'Press and hold the button in that email, choose Copy link, then paste it into Armoury without opening it.',
  'If the email contains a code, enter the code instead.',
  '',
  'Keep the link private. Never share this page address or an email code.',
].join('\n');

Deno.serve((request) => {
  const read = request.method === 'GET' || request.method === 'HEAD';
  return new Response(request.method === 'GET' ? help : null, {
    status: read ? 200 : 405,
    headers: {
      'Content-Type': 'text/plain; charset=utf-8',
      'Cache-Control': 'no-store',
      'Content-Security-Policy': "default-src 'none'; frame-ancestors 'none'",
      'Referrer-Policy': 'no-referrer',
      'X-Content-Type-Options': 'nosniff',
      'Allow': 'GET, HEAD',
    },
  });
});
