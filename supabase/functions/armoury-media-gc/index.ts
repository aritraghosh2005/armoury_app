import { createClient } from 'npm:@supabase/supabase-js@2.119.2';

const url = Deno.env.get('SUPABASE_URL');
const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
const secret = Deno.env.get('ARMOURY_MEDIA_GC_SECRET');
const text = new TextEncoder();
async function matches(value: string, expected: string) {
  const [a, b] = await Promise.all(
    [value, expected].map(async (v) => new Uint8Array(await crypto.subtle.digest('SHA-256', text.encode(v)))),
  );
  let difference = 0;
  for (let i = 0; i < a.length; i++) difference |= a[i] ^ b[i];
  return difference === 0;
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response(null, { status: 405 });
  if (!url || !key || !secret || secret.length < 32) return new Response(null, { status: 503 });
  const provided = req.headers.get('x-armoury-gc-secret');
  if (!provided || !(await matches(provided, secret))) return new Response(null, { status: 401 });
  const client = createClient(url, key, { auth: { autoRefreshToken: false, persistSession: false } });
  const { data: keys, error: claimError } = await client.rpc('armoury_media_gc_claim');
  if (claimError || !Array.isArray(keys)) return new Response(null, { status: 502 });
  if (!keys.length) return Response.json({ removed: 0 });
  const { error: removalError } = await client.storage.from('component-images').remove(keys);
  // Keep the lease on a failure; the next run retries the same keys.
  if (removalError) return new Response(null, { status: 502 });
  const { error: finishError } = await client.rpc('armoury_media_gc_finish', { p_keys: keys });
  if (finishError) return new Response(null, { status: 502 });
  return Response.json({ removed: keys.length });
});
