// End-to-end smoke test. Run only on a freshly started, disposable local stack.
import assert from 'node:assert/strict';
import { createHmac, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { setTimeout as wait } from 'node:timers/promises';

const api = 'http://127.0.0.1:55421';
const mail = 'http://127.0.0.1:55425';
const stop = (reason) => { throw new Error(reason); };
if (process.env.ARMOURY_EPHEMERAL_TEST !== '1') stop('Requires a disposable local stack');
const config = JSON.parse(readFileSync(0, 'utf8'));
assert.equal(config.API_URL, api, 'Refusing to run outside the expected local stack');
const clientKey = config.PUBLISHABLE_KEY || config.ANON_KEY;
const serviceKey = config.SERVICE_ROLE_KEY;
if (typeof clientKey !== 'string' || !serviceKey?.startsWith('eyJ')) {
  stop('Local Supabase status did not supply the local API keys');
}
const pass = randomUUID() + '-Aa4!';
const memberEmail = `armoury-ci-${randomUUID()}@example.com`;
const ownerEmail = 'aritraghosh.ag2005@gmail.com';

async function request(path, { token, method = 'POST', json, binary, headers = {}, label, expect = 200 } = {}) {
  const service = token === serviceKey;
  const req = await fetch(api + path, {
    method,
    headers: {
      apikey: service ? serviceKey : clientKey,
      ...(token ? { Authorization: 'Bearer ' + token } : {}),
      ...(json !== undefined ? { 'Content-Type': 'application/json' } : {}),
      ...headers,
    },
    body: json !== undefined ? JSON.stringify(json) : binary,
    redirect: 'error',
    signal: AbortSignal.timeout(15000),
  });
  if (!(Array.isArray(expect) ? expect.includes(req.status) : req.status === expect)) {
    // Do not print response bodies, email tokens, or session credentials.
    stop(`${label ?? path}: unexpected HTTP ${req.status}, expected ${expect}`);
  }
  if (req.headers.get('content-type')?.includes('application/json')) return req.json();
  return Buffer.from(await req.arrayBuffer());
}

const rpc = (name, token, json, expect) => request('/rest/v1/rpc/' + name, { token, json, expect, label: name });
const auth = (suffix, json, expect, token) => request('/auth/v1/' + suffix, { json, expect, token });
async function registration(token, id) {
  return rpc('armoury_register_device', token, {
    p_device_id: id, p_device_name: 'Disposable CI device', p_platform: 'ci',
  });
}
// RFC 6238 codes are generated only for newly enrolled disposable test factors.
function totp(secret) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const bits = Array.from(secret.replace(/=+$/, ''), c => {
    const n = alphabet.indexOf(c);
    if (n < 0) stop('Invalid synthetic enrollment response');
    return n.toString(2).padStart(5, '0');
  }).join('');
  const key = Buffer.from(bits.match(/.{8}/g).map(byte => parseInt(byte, 2)));
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30000)));
  const digest = createHmac('sha1', key).update(counter).digest();
  const value = digest.readUInt32BE(digest.at(-1) & 15) & 0x7fffffff;
  return String(value % 1000000).padStart(6, '0');
}
async function challenge(token, factor) {
  const path = 'factors/' + factor.id;
  const ch = await auth(path + '/challenge', {}, [200,201], token);
  const result = await auth(path + '/verify', {
    challenge_id: ch.id, code: totp(factor.totp.secret),
  }, 200, token);
  assert.ok(result.access_token, 'No verified session');
  return result.access_token;
}
async function enroll(token) {
  const factor = await auth('factors', {
    factor_type: 'totp', friendly_name: 'Disposable QA', issuer: 'Armoury',
  }, [200,201], token);
  return {factor, token: await challenge(token, factor)};
}
async function latestOtp(email, previous) {
  const url = mail + '/view/latest.html?' + new URLSearchParams({query: 'to:' + email});
  for (let i = 0; i < 20; i++) {
    const res = await fetch(url, {redirect: 'error', signal: AbortSignal.timeout(4000)});
    if (res.ok) {
      const html = await res.text();
      const otp = html.match(/>\s*(\d{6})\s*<\/p>/)?.[1];
      if (otp && otp !== previous) return otp;
    }
    await wait(500);
  }
  stop('No six-digit OTP from the configured localhost Mailpit template');
}

const settings = await request('/auth/v1/settings', {method: 'GET'});
assert.equal(settings.disable_signup, true, 'Public signup must remain disabled');
assert.equal(settings.external.email, true, 'Invited accounts need the email provider');

// Confirm the bootstrap identity using the local Auth Admin API only; no
// messages are sent to the real owner. The ordinary member uses real local OTP.
const owner = await auth('admin/users', {email: ownerEmail, password: pass, email_confirm: true}, [200, 201], serviceKey);
assert.equal(owner.email, ownerEmail);
const ownerSession = await auth('token?grant_type=password', {email: ownerEmail, password: pass});
const ownerId = randomUUID();
assert.equal((await registration(ownerSession.access_token, ownerId)).role, 'super_admin');
await rpc('armoury_admin_list_users', ownerSession.access_token, {p_device_id:ownerId}, 403);
const ownerMfa = await enroll(ownerSession.access_token);
const ownerToken = ownerMfa.token;
await rpc('armoury_admin_list_users', ownerToken, {p_device_id:ownerId});
await auth('signup', {email:memberEmail, password:pass}, [400,403,422]);
await auth('otp', {email:memberEmail, create_user:false}, [400,403,422]);
await auth('invite', {email:memberEmail}, [200,201], serviceKey);
// The first sign-in uses the invitation code, with no browser redirect.
const inviteCode = await latestOtp(memberEmail);
const accepted = await auth('verify', {type:'invite', email:memberEmail, token:inviteCode});
assert.ok(accepted.access_token && accepted.user?.id);
await auth('verify', {type:'invite', email:memberEmail, token:inviteCode}, [400,403,422]);
await wait(1300);
await auth('otp', {email:memberEmail, create_user:false}, [200,204]);
const otp = await latestOtp(memberEmail, inviteCode);
const wrong = otp === '000000' ? '999999' : '000000';
await auth('verify', {email: memberEmail, token: wrong, type: 'email'}, [400, 403, 422]);
const member = await auth('verify', {email: memberEmail, token: otp, type: 'email'});
assert.equal(member.user?.id, accepted.user.id);
assert.ok(member.access_token && member.user?.id, 'Verification should return a user session');
const device = randomUUID();
let token = member.access_token;
await auth('verify', {email:memberEmail, token:otp, type:'email'}, [400,403,422]);
assert.equal((await registration(token, device)).status, 'pending');
const changes = {p_device_id: device, p_since: 0, p_limit: 30};
await rpc('armoury_changes_since', token, changes, 403);
const set = (role) => rpc('armoury_admin_set_user', ownerToken, {
  p_device_id: ownerId, p_target_id: member.user.id, p_status: 'active', p_role: role,
});
const comp = 'ci-' + randomUUID();
const path = comp + '/fixture.png';
const media = '/functions/v1/armoury-media?' + new URLSearchParams({path});
const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/iOMAAAAASUVORK5CYII=', 'base64');
const upload = { method: 'PUT', binary: png, token, headers: {'Content-Type':'image/png','x-armoury-device-id':device} };
const component = {
  p_device_id:device, p_operation_id:randomUUID(), p_component_id:comp,
  p_kind:'create', p_component:{name:'Synthetic CI component '+comp,qty:1,image:'storage://component-images/'+path},
};
await set('viewer');
assert.equal((await registration(token, device)).role, 'viewer');
await rpc('armoury_changes_since', token, changes);
await rpc('armoury_apply_operation', token, component, 403);
await request(media, {...upload, expect:403});
await set('admin');
assert.equal((await registration(token, device)).role, 'admin');
await rpc('armoury_changes_since', token, changes, 403);
await request(media, {...upload, expect:403});
// Establish the promoted user's password through the same recovery flow as the app.
await wait(1300);
await auth('recover', {email:memberEmail}, [200,204]);
const recoveryCode = await latestOtp(memberEmail, otp);
const recovery = await auth('verify', {email:memberEmail, type:'recovery', token:recoveryCode});
await request('/auth/v1/user', {method:'PUT', token:recovery.access_token, json:{password:pass}});
const admin = await auth('token?grant_type=password', {email:memberEmail, password:pass});
await rpc('armoury_changes_since', admin.access_token, changes, 403);
const adminMfa = await enroll(admin.access_token);
token = adminMfa.token;
upload.token = token;
await request(media, upload);
const created = await rpc('armoury_apply_operation', token, component);
assert.equal(created.component.image, component.p_component.image);
// Model a caller that did not persist the first HTTP acknowledgement.
const replayed = await rpc('armoury_apply_operation', token, component);
assert.deepEqual(replayed, created, 'A retry must return the original revision and result');
const afterReplay = await rpc('armoury_changes_since', token, {
  ...changes, p_since: created.revision - 1,
});
assert.deepEqual(
  afterReplay.changes.filter(({id}) => id === comp).map(({revision}) => revision),
  [created.revision],
  'A retry must not create another change-feed entry',
);
const history = await rpc('armoury_audit', token, {p_device_id: device, p_limit:30});
assert.equal(
  history.items.filter(({action, componentName}) =>
    action === 'create' && componentName === component.p_component.name).length,
  1,
  'A retry must not create another audit entry',
);
const received = await request(media, {method:'GET', token, headers:{'x-armoury-device-id':device}});
assert.ok(Buffer.isBuffer(received) && received.equals(png), 'Downloaded image should match exact uploaded bytes');
await set('viewer');
await rpc('armoury_apply_operation', token, {...component, p_operation_id:randomUUID()}, 403);
await request(media, {...upload, expect:403});
const viewerPhoto = await request(media, {method:'GET', token, headers:{'x-armoury-device-id':device}});
assert.ok(viewerPhoto.equals(png), 'Viewer lost read access after demotion');
await rpc('armoury_admin_list_users', token, {p_device_id:device}, 403);
await wait(1300);
await auth('recover', {email:memberEmail}, [200,204]);
const nextCode = await latestOtp(memberEmail, recoveryCode);
const recoveryWithFactor = await auth('verify', {email:memberEmail,type:'recovery',token:nextCode});
// Wait for a fresh code rather than replaying the enrollment challenge.
await wait(31000 - (Date.now() % 30000));
const recovered = await challenge(recoveryWithFactor.access_token, adminMfa.factor);
const replacement = randomUUID() + '-Aa4!';
await request('/auth/v1/user', {method:'PUT', token:recovered, json:{password:replacement}});
await auth('token?grant_type=password', {email:memberEmail,password:replacement});
console.log('Armoury smoke passed: MFA enrollment, challenge, recovery, email OTP, pending approval, owner bootstrap, role changes, idempotent retry, and private image round trip.');
