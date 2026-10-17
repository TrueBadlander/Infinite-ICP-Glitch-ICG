// Calls a guarded indexer query (get_events_count) with every kind of user identity the JS agent
// can produce, and checks guard_query lets them all through. Used by test_guard_query_callers_local.sh.
// Usage: node tests/guard_query_callers.cjs <indexer-canister-id>
const { HttpAgent, Actor, AnonymousIdentity } = require('@dfinity/agent');
const { Ed25519KeyIdentity, ECDSAKeyIdentity, DelegationChain, DelegationIdentity } = require('@dfinity/identity');

const canisterId = process.argv[2];
const idl = ({ IDL }) => IDL.Service({ get_events_count: IDL.Func([], [IDL.Nat], ['query']) });
let failed = 0;

function describe(p) {
  const b = p.toUint8Array();
  return `${b.length} bytes, class byte 0x${(b[b.length - 1] ?? 0).toString(16).padStart(2, '0')}`;
}

async function expectAllowed(name, identity) {
  const agent = await HttpAgent.create({ host: 'http://127.0.0.1:4943', identity, shouldFetchRootKey: true });
  const actor = Actor.createActor(idl, { agent, canisterId });
  const who = describe(await agent.getPrincipal());
  try {
    await actor.get_events_count();
    console.log(`PASS: ${name} (${who}) is allowed`);
  } catch (e) {
    failed++;
    console.log(`FAIL: ${name} (${who}) was rejected`);
    console.log(`      ${String(e.message).split('\n').find(l => /trap|reject|not allowed/i.test(l)) || e.message}`);
  }
}

(async () => {
  await expectAllowed('anonymous', new AnonymousIdentity());
  await expectAllowed('Ed25519 key', Ed25519KeyIdentity.generate());
  await expectAllowed('ECDSA P-256 key (WebAuthn / passkey)', await ECDSAKeyIdentity.generate());
  // Internet Identity, NFID and wallet sessions sign with a session key delegated from a root key;
  // the caller is the root key's principal
  const session = Ed25519KeyIdentity.generate();
  const expiry = new Date(Date.now() + 3600e3);
  const p256Root = await ECDSAKeyIdentity.generate();
  await expectAllowed('delegation, P-256 root -> Ed25519 session',
    DelegationIdentity.fromDelegation(session, await DelegationChain.create(p256Root, session.getPublicKey(), expiry)));
  const edRoot = Ed25519KeyIdentity.generate();
  await expectAllowed('delegation, Ed25519 root -> Ed25519 session',
    DelegationIdentity.fromDelegation(session, await DelegationChain.create(edRoot, session.getPublicKey(), expiry)));
  process.exit(failed ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
