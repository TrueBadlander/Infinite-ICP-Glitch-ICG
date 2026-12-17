import { Actor, HttpAgent } from '@dfinity/agent';
import { IDL } from '@dfinity/candid';

// Minimal IDL — only the two functions the Worker needs
const idlFactory = ({ IDL: I }: { IDL: typeof IDL }) =>
  I.Service({
    check:   I.Func([I.Text, I.Text], [I.Bool], ['query']),
    consume: I.Func([I.Text], [], []),
  });

async function getActor(canisterId: string, host = 'https://ic0.app') {
  const isLocal = host.includes('127.0.0.1') || host.includes('localhost');
  const agent = await HttpAgent.create({
    host,
    ...(isLocal ? { shouldFetchRootKey: true } : {}),
  });
  return Actor.createActor(idlFactory as any, { agent, canisterId });
}

// Returns true if the given principal actually called verify(nonce) on the canister
export async function checkNonce(
  canisterId: string,
  nonce: string,
  principal: string,
  host?: string,
): Promise<boolean> {
  const actor = await getActor(canisterId, host);
  return (actor as any).check(nonce, principal) as Promise<boolean>;
}

// Deletes the nonce from canister storage after a successful wallet link
export async function consumeNonce(canisterId: string, nonce: string, host?: string): Promise<void> {
  const actor = await getActor(canisterId, host);
  await (actor as any).consume(nonce);
}
