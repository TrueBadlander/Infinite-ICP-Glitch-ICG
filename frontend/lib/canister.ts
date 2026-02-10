import { Actor, HttpAgent } from '@dfinity/agent';
import { Principal } from '@dfinity/principal';

// Canister IDs on mainnet
const INDEXER_CANISTER_ID = 'udbuc-haaaa-aaaap-qqgkq-cai';
const TOKEN_CANISTER_ID = 'chgyj-pyaaa-aaaap-qruaa-cai';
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

  const DistributionTimerInfo = IDL.Record({
    'nextDistributionTime' : IDL.Int,
    'secondsRemaining' : IDL.Nat,
    'distributionIntervalMinutes' : IDL.Nat,
    'isTimerRunning' : IDL.Bool,
    'lastDistributionTime' : IDL.Int,
  });

  const IndexerStatus = IDL.Record({
    'token' : IDL.Opt(IDL.Principal),
    'lastIndex' : IDL.Opt(IDL.Nat),
    'accounts' : IDL.Nat,
    'updatedAtNanos' : IDL.Int,
    'dexCanister' : IDL.Opt(IDL.Principal),
    'poolCanister' : IDL.Opt(IDL.Principal),
    'icpCanister' : IDL.Opt(IDL.Principal),
    'swapThreshold' : IDL.Nat,
    'swapIntervalMinutes' : IDL.Nat,
    'icgTokenFee' : IDL.Nat,
    'icpTokenFee' : IDL.Nat,
    'swapZeroForOne' : IDL.Bool,
    'swapBurnRatePercent' : IDL.Nat,
    'totalIcgBurnedForSwaps' : IDL.Nat,
    'balanceSyncTimerRunning' : IDL.Bool,
    'balanceSyncIntervalMinutes' : IDL.Nat,
    'distributionTimerRunning' : IDL.Bool,
    'distributionIntervalMinutes' : IDL.Nat,
    'swapTimerRunning' : IDL.Bool,
    'distributionBatchSize' : IDL.Nat,
    'parallelTransferLimit' : IDL.Nat,
    'minRewardThreshold' : IDL.Nat,
    'lastDistributionTimestamp' : IDL.Int,
    'distributionRound' : IDL.Nat,
  });

  return IDL.Service({
    'get_recent_snapshots' : IDL.Func(
      [IDL.Nat],
      [IDL.Vec(DistributionSnapshot)],
      ['query'],
    ),
    'get_distribution_timer_info' : IDL.Func(
      [],
      [DistributionTimerInfo],
      ['query'],
    ),
    'get_rewards_preview' : IDL.Func(
      [IDL.Nat, IDL.Nat],
      [IDL.Record({
        'availableICP' : IDL.Nat,
        'totalUserBalances' : IDL.Nat,
        'accounts' : IDL.Vec(IDL.Record({
          'account' : Account,
          'balance' : IDL.Nat,
          'reward' : IDL.Nat,
        })),
        'totalAccounts' : IDL.Nat,
      })],
      [],
    ),
    'status' : IDL.Func(
      [],
      [IndexerStatus],
      ['query'],
    ),
    'get_swap_quote_test' : IDL.Func(
      [IDL.Nat, IDL.Opt(IDL.Bool)],
      [IDL.Nat],
      [],
    ),
    'calculate_estimated_rewards' : IDL.Func(
      [IDL.Nat, IDL.Nat, IDL.Nat],
      [IDL.Record({
        'taxCollectedUSD' : IDL.Nat,
        'taxCollectedICP' : IDL.Nat,
        'totalICGSupply' : IDL.Nat,
        'userSharePercent' : IDL.Nat,
        'userDailyRewardICP' : IDL.Nat,
      })],
      [],
    ),
  });
};

// Token canister IDL Factory (for icrc1_total_supply)
export const tokenIdlFactory = ({ IDL }: any) => {
  return IDL.Service({
    'icrc1_total_supply': IDL.Func([], [IDL.Nat], ['query']),
  });
};

// Create actor instance for indexer canister
export async function createCanisterActor() {
  const agent = new HttpAgent({ 
    host: MAINNET_HOST,
  });
  
  // For mainnet, we don't need to fetch root key
  // Only needed for local development
  
  const actor = Actor.createActor(idlFactory, {
    agent,
    canisterId: Principal.fromText(INDEXER_CANISTER_ID),
  });
  
  return actor;
}

// Create actor instance for token canister
export async function createTokenCanisterActor() {
  const agent = new HttpAgent({ 
    host: MAINNET_HOST,
  });
  
  const actor = Actor.createActor(tokenIdlFactory, {
    agent,
    canisterId: Principal.fromText(TOKEN_CANISTER_ID),
  });
  
  return actor;
}

// Type definitions
export type TopRecipient = {
  principal: string;
  amount: number; // Amount in ICP (converted from e8s)
};

export type DistributionTimerInfo = {
  nextDistributionTime: Date;
  secondsRemaining: number;
  distributionIntervalMinutes: number;
  isTimerRunning: boolean;
  lastDistributionTime: Date;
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
// Always fetches only the most recent snapshot
export async function getRecentSnapshots(): Promise<TopRecipient[]> {
  try {
    const actor = await createCanisterActor();
    const snapshots = await (actor as any).get_recent_snapshots(1) as DistributionSnapshotData[];
    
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
    
    console.log('[getRecentSnapshots] Processing topRecipients:', mostRecentSnapshot.topRecipients.length, 'recipients');
    
    mostRecentSnapshot.topRecipients.forEach((recipient, index) => {
      try {
        const [account, amount] = recipient;
        const principalText = typeof account.owner === 'string' 
          ? account.owner 
          : account.owner.toText();
        
        console.log(`[getRecentSnapshots] Recipient ${index}:`, {
          principal: principalText.slice(0, 10) + '...',
          amountRaw: amount.toString(),
          amountNumber: Number(amount),
          amountICP: Number(amount) / 1e8
        });
        
        topRecipients.push({
          principal: principalText,
          amount: Number(amount) / 1e8, // Convert from e8s to ICP
        });
      } catch (err) {
        console.error('Error processing recipient:', err, recipient);
      }
    });
    
    // Don't re-sort - backend already returns them in the correct order
    // The backend sorts by actual distribution priority, not just amount
    
    console.log('Final top recipients from most recent snapshot:', topRecipients);
    
    return topRecipients;
  } catch (error) {
    console.error('Error fetching recent snapshots:', error);
    throw error;
  }
}

// Fetch distribution timer info
export async function getDistributionTimerInfo(): Promise<DistributionTimerInfo> {
  try {
    const actor = await createCanisterActor();
    const timerInfo = await (actor as any).get_distribution_timer_info() as {
      nextDistributionTime: bigint;
      secondsRemaining: bigint;
      distributionIntervalMinutes: bigint;
      isTimerRunning: boolean;
      lastDistributionTime: bigint;
    };
    
    // Convert nanoseconds to milliseconds for JavaScript Date
    const nextDistributionTime = new Date(Number(timerInfo.nextDistributionTime) / 1_000_000);
    const lastDistributionTime = new Date(Number(timerInfo.lastDistributionTime) / 1_000_000);
    
    return {
      nextDistributionTime,
      secondsRemaining: Number(timerInfo.secondsRemaining),
      distributionIntervalMinutes: Number(timerInfo.distributionIntervalMinutes),
      isTimerRunning: timerInfo.isTimerRunning,
      lastDistributionTime,
    };
  } catch (error) {
    console.error('Error fetching distribution timer info:', error);
    throw error;
  }
}

// Fetch total burned ICG amount
export async function getTotalBurnedICG(): Promise<number> {
  try {
    const actor = await createCanisterActor();
    const status = await (actor as any).status() as {
      totalIcgBurnedForSwaps: bigint;
    };
    
    // Convert from e8s to ICG (8 decimals)
    return Number(status.totalIcgBurnedForSwaps) / 100_000_000;
  } catch (error) {
    console.error('Error fetching total burned ICG:', error);
    throw error;
  }
}

// Fetch total ICG supply from token canister
export async function getTotalICGSupply(): Promise<number> {
  try {
    const actor = await createTokenCanisterActor();
    const totalSupply = await (actor as any).icrc1_total_supply() as bigint;
    
    // Convert from e8s to ICG (8 decimals)
    return Number(totalSupply) / 100_000_000;
  } catch (error) {
    console.error('Error fetching total ICG supply:', error);
    throw error;
  }
}

// Calculate potential rewards based on user balance and trading volume (frontend-only)
export async function calculatePotentialRewards(
  userBalanceICG: number,      // User's ICG balance in tokens (not e8s)
  tradingVolumeUSD: number,    // Trading volume in USD
  icpPriceUSD: number          // Current ICP price in USD
): Promise<{
  totalICGSupply: number;
  taxCollectedUSD: number;
  taxCollectedICP: number;
  userSharePercent: number;
  userDailyRewardICP: number;
  userDailyRewardUSD: number;
}> {
  try {
    // Step 1: Get total ICG supply from token canister
    const totalICGSupply = await getTotalICGSupply();
    
    // Step 2: Calculate 4% tax from trading volume (USD)
    const taxCollectedUSD = tradingVolumeUSD * 0.04;
    
    // Step 3: Convert tax from USD to ICP
    const taxCollectedICP = taxCollectedUSD / icpPriceUSD;
    
    // Step 4: Calculate user's share percentage
    const userSharePercent = totalICGSupply > 0 ? (userBalanceICG / totalICGSupply) * 100 : 0;
    
    // Step 5: Calculate user's daily reward in ICP
    const userDailyRewardICP = totalICGSupply > 0 ? (userBalanceICG / totalICGSupply) * taxCollectedICP : 0;
    
    // Step 6: Convert user's reward to USD
    const userDailyRewardUSD = userDailyRewardICP * icpPriceUSD;

    return {
      totalICGSupply,
      taxCollectedUSD,
      taxCollectedICP,
      userSharePercent,
      userDailyRewardICP,
      userDailyRewardUSD,
    };
  } catch (error) {
    console.error('Error calculating potential rewards:', error);
    return {
      totalICGSupply: 0,
      taxCollectedUSD: 0,
      taxCollectedICP: 0,
      userSharePercent: 0,
      userDailyRewardICP: 0,
      userDailyRewardUSD: 0,
    };
  }
}

