import { Actor, HttpAgent } from '@dfinity/agent';
import { Principal } from '@dfinity/principal';

// Canister ID on mainnet
const CANISTER_ID = 'udbuc-haaaa-aaaap-qqgkq-cai';
const MAINNET_HOST = 'https://ic0.app';

// IDL Factory based on the provided DID file
export const idlFactory = ({ IDL }: any) => {
  const TransferError = IDL.Variant({
    'GenericError' : IDL.Record({
      'message' : IDL.Text,
      'error_code' : IDL.Nat,
    }),
    'TemporarilyUnavailable' : IDL.Null,
    'BadBurn' : IDL.Record({ 'min_burn_amount' : IDL.Nat }),
    'Duplicate' : IDL.Record({ 'duplicate_of' : IDL.Nat }),
    'BadFee' : IDL.Record({ 'expected_fee' : IDL.Nat }),
    'CreatedInFuture' : IDL.Record({ 'ledger_time' : IDL.Nat64 }),
    'TooOld' : IDL.Null,
    'InsufficientFunds' : IDL.Record({ 'balance' : IDL.Nat }),
  });

  const Account = IDL.Record({
    'owner' : IDL.Principal,
    'subaccount' : IDL.Opt(IDL.Vec(IDL.Nat8)),
  });

  const DistributionSnapshot = IDL.Record({
    'availableICP' : IDL.Nat,
    'distributedICP' : IDL.Nat,
    'endTimestamp' : IDL.Int,
    'totalUserBalances' : IDL.Nat,
    'totalAccounts' : IDL.Nat,
    'startTimestamp' : IDL.Int,
    'feePerTransfer' : IDL.Nat,
    'successful' : IDL.Nat,
    'failed' : IDL.Nat,
    'round' : IDL.Nat,
    'topRecipients' : IDL.Vec(IDL.Tuple(Account, IDL.Nat)),
  });

  return IDL.Service({
    'get_recent_snapshots' : IDL.Func(
      [IDL.Nat],
      [IDL.Vec(DistributionSnapshot)],
      ['query'],
    ),
  });
};

// Create actor instance
export async function createCanisterActor() {
  const agent = new HttpAgent({ 
    host: MAINNET_HOST,
  });
  
  // For mainnet, we don't need to fetch root key
  // Only needed for local development
  
  const actor = Actor.createActor(idlFactory, {
    agent,
    canisterId: Principal.fromText(CANISTER_ID),
  });
  
  return actor;
}

// Type definitions
export type TopRecipient = {
  principal: string;
  amount: number; // Amount in ICP (converted from e8s)
};

type DistributionSnapshotData = {
  availableICP: bigint;
  distributedICP: bigint;
  endTimestamp: bigint;
  totalUserBalances: bigint;
  totalAccounts: bigint;
  startTimestamp: bigint;
  feePerTransfer: bigint;
  successful: bigint;
  failed: bigint;
  round: bigint;
  topRecipients: Array<[{ owner: Principal; subaccount?: Uint8Array[] }, bigint]>;
};

// Fetch recent snapshots and extract top recipients
export async function getRecentSnapshots(count: number = 5): Promise<TopRecipient[]> {
  try {
    const actor = await createCanisterActor();
    const snapshots = await (actor as any).get_recent_snapshots(count) as DistributionSnapshotData[];
    
    // Debug: Log the raw data structure
    console.log('Raw snapshots data:', JSON.stringify(snapshots, (key, value) => {
      if (typeof value === 'bigint') {
        return value.toString();
      }
      if (value && typeof value === 'object' && value.constructor === Object) {
        return value;
      }
      return value;
    }, 2));
    
    // Use only the most recent snapshot's topRecipients (first in the array)
    // Don't aggregate across multiple snapshots to avoid showing recipients from older rounds
    if (snapshots.length === 0 || !snapshots[0].topRecipients || snapshots[0].topRecipients.length === 0) {
      console.warn('No snapshots or topRecipients found');
      return [];
    }
    
    // Get recipients from the most recent snapshot only
    const mostRecentSnapshot = snapshots[0];
    const topRecipients: TopRecipient[] = [];
    
    mostRecentSnapshot.topRecipients.forEach((recipient) => {
      try {
        const [account, amount] = recipient;
        const principalText = typeof account.owner === 'string' 
          ? account.owner 
          : account.owner.toText();
        
        topRecipients.push({
          principal: principalText,
          amount: Number(amount) / 1e8, // Convert from e8s to ICP
        });
      } catch (err) {
        console.error('Error processing recipient:', err, recipient);
      }
    });
    
    // Sort by amount (descending) - they should already be sorted, but just in case
    topRecipients.sort((a, b) => b.amount - a.amount);
    
    console.log('Final top recipients from most recent snapshot:', topRecipients);
    
    return topRecipients;
  } catch (error) {
    console.error('Error fetching recent snapshots:', error);
    throw error;
  }
}

