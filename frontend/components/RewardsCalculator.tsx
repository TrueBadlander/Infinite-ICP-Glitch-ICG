import Image from "next/image";
import { useEffect, useMemo, useState } from "react";
import { useGlitch } from "react-powerglitch";
import { calculatePotentialRewards } from "@/lib/canister";

const hashLine = "#".repeat(60);
const hashColumn = "#".repeat(32);

const formatCurrency = (value: number) =>
  new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
    maximumFractionDigits: 0,
    minimumFractionDigits: 0,
  }).format(value);


// Total supply constant (1 billion tokens)
const TOTAL_SUPPLY = 1_000_000_000;

export function RewardsCalculator() {
  const [icpPrice, setIcpPrice] = useState(3.2); // Default fallback price
  const titleGlitch = useGlitch({
    slice: {
      count: 1,
      velocity: 1,
    },
    shake: {
      velocity: 1,
      amplitudeX: 0.02,
      amplitudeY: 0.02,
    },
  });

  const [volume, setVolume] = useState(100_000);
  const [tokenAmount, setTokenAmount] = useState(1_000_000);
  const [realTimeData, setRealTimeData] = useState({
    totalICGSupply: 1_000_000_000,
    taxCollectedICP: 0,
    userDailyRewardICP: 0,
    userSharePercent: 0,
  });
  const [isLoadingData, setIsLoadingData] = useState(false);

  // Fetch real-time data from canister when volume or token amount changes
  useEffect(() => {
    let isCancelled = false;

    async function fetchRewardsData() {
      if (volume <= 0 || tokenAmount <= 0 || icpPrice <= 0) return;

      setIsLoadingData(true);
      try {
        const data = await calculatePotentialRewards(tokenAmount, volume, icpPrice);
        if (!isCancelled) {
          setRealTimeData({
            totalICGSupply: data.totalICGSupply,
            taxCollectedICP: data.taxCollectedICP,
            userDailyRewardICP: data.userDailyRewardICP,
            userSharePercent: data.userSharePercent,
          });
        }
      } catch (error) {
        console.error("Failed to fetch rewards data:", error);
      } finally {
        if (!isCancelled) {
          setIsLoadingData(false);
        }
      }
    }

    // Debounce the API call - wait 500ms after user stops typing
    const timeoutId = setTimeout(fetchRewardsData, 500);
    
    return () => {
      isCancelled = true;
      clearTimeout(timeoutId);
    };
  }, [volume, tokenAmount, icpPrice]);

  // Fetch ICP price from CoinGecko
  useEffect(() => {
    async function fetchIcpPrice() {
      try {
        const response = await fetch(
          "https://api.coingecko.com/api/v3/simple/price?ids=internet-computer&vs_currencies=usd"
        );
        const data = await response.json();
        if (data["internet-computer"]?.usd) {
          setIcpPrice(data["internet-computer"].usd);
        }
      } catch (error) {
        console.error("Failed to fetch ICP price:", error);
        // Keep using fallback price on error
      }
    }

    fetchIcpPrice();
    // Refresh price every 60 seconds
    const interval = setInterval(fetchIcpPrice, 60000);
    return () => clearInterval(interval);
  }, []);

  // Calculate daily rewards pool (4% of volume converted to ICP)
  const dailyRewardsPool = useMemo(() => volume * 0.04, [volume]);
  
  // Use real-time data from canister
  const userDailyEarnings = useMemo(() => {
    return realTimeData.userDailyRewardICP * icpPrice; // Convert ICP to USD
  }, [realTimeData.userDailyRewardICP, icpPrice]);
  
  // Calculate monthly projection (daily * 30)
  const monthlyProjection = useMemo(() => userDailyEarnings * 30, [userDailyEarnings]);
  
  // Convert to ICP
  const userDailyEarningsSOL = useMemo(() => realTimeData.userDailyRewardICP, [realTimeData.userDailyRewardICP]);
  const monthlyProjectionSOL = useMemo(() => realTimeData.userDailyRewardICP * 30, [realTimeData.userDailyRewardICP]);
  const dailyRewardsPoolICP = useMemo(() => realTimeData.taxCollectedICP, [realTimeData.taxCollectedICP]);
  
  const tokenSharePercent = useMemo(
    () => realTimeData.userSharePercent,
    [realTimeData.userSharePercent],
  );
  
  const totalSupply = useMemo(() => realTimeData.totalICGSupply, [realTimeData.totalICGSupply]);
  
  const volumePercent = useMemo(
    () => Math.min((volume / 1_000_000) * 100, 100),
    [volume],
  );

  const formatNumber = (value: number) => {
    return new Intl.NumberFormat("en-US", {
      maximumFractionDigits: 0,
      minimumFractionDigits: 0,
    }).format(value);
  };
  
  const formatSOL = (value: number) => {
    return new Intl.NumberFormat("en-US", {
      maximumFractionDigits: 1,
      minimumFractionDigits: 1,
    }).format(value);
  };

  const handleVolumeChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    const raw = e.target.value.replace(/[^0-9.]/g, "");
    const next = parseFloat(raw);
    if (Number.isNaN(next)) {
      setVolume(0);
    } else {
      setVolume(Math.max(0, Math.min(next, 1_000_000)));
    }
  };

  const handleTokenAmountChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    const raw = e.target.value.replace(/[^0-9.]/g, "");
    const next = parseFloat(raw);
    if (Number.isNaN(next)) {
      setTokenAmount(0);
    } else {
      setTokenAmount(Math.max(0, Math.min(next, totalSupply > 0 ? totalSupply : TOTAL_SUPPLY)));
    }
  };

  return (
    <section className="mt-0 sm:mt-0 lg:mt-0 w-full text-white relative">
      {/* Top hash border - full width, touching edges */}
      <div className="absolute top-0 overflow-hidden font-mono text-white/30 whitespace-nowrap text-xs sm:text-sm z-20" style={{ letterSpacing: '0.3em', left: '50%', transform: 'translateX(-50%)', width: '100vw' }}>
        {"#".repeat(1000)}
      </div>
      {/* Background */}
      <div className="absolute inset-0" aria-hidden="true">
        <Image
          src="/HERO-BACKGROUD.gif"
          alt=""
          fill
          sizes="100vw"
          className="object-cover"
          loading="lazy"
          unoptimized
        />
        <div className="absolute inset-0 bg-black/30"></div>
      </div>
      <header className="relative z-10 mb-0 mt-2 sm:mt-3 w-screen text-center font-mono overflow-hidden py-1 sm:py-2" style={{ marginLeft: 'calc(50% - 50vw)', width: '100vw', maxWidth: '100vw' }}>
        <div className="absolute inset-0" aria-hidden="true">
            <Image
              src="/BACKGROUND.gif"
              alt=""
              fill
              sizes="100vw"
              loading="lazy"
              unoptimized
            className="object-cover opacity-80"
            />
          </div>
          {/* Black gradient overlay on lower portion where text is placed */}
          <div className="absolute inset-0 bg-gradient-to-b from-transparent via-black/40 to-black" />
        <div className="relative z-10 mx-auto max-w-7xl px-4 sm:px-6 md:px-8 pt-2 sm:pt-3 md:pt-4">
          <h1
            ref={titleGlitch.ref}
            className="flicker-gradient uppercase text-white mb-1 sm:mb-2 text-center text-4xl sm:text-3xl md:text-4xl lg:text-6xl xl:text-7xl"
            style={{ fontFamily: 'var(--font-vt323)', fontWeight: '400', letterSpacing: '0.15em' }}
            data-text="REWARDS CALCULATOR"
          >
                REWARDS CALCULATOR
          </h1>
        </div>
            </header>
      
      {/* Gap between background image section and rectangles below */}
      <div className="mt-6 sm:mt-4"></div>

      <div className="relative z-10 mx-auto w-full max-w-2xl px-6 sm:px-6 md:px-8" style={{ marginLeft: 'auto', marginRight: 'auto' }}>
        <div className="relative mx-auto w-full px-4 py-6 sm:px-5 sm:py-6 md:px-6 md:py-8">
          {/* Top border */}
          <div className="absolute top-0 left-3 right-3 text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap" style={{ letterSpacing: '0.3em' }}>
            {"#".repeat(200)}
          </div>
          {/* Bottom border */}
          <div className="absolute bottom-0 left-3 right-3 text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap" style={{ letterSpacing: '0.3em' }}>
            {"#".repeat(200)}
          </div>
          {/* Left border */}
          <div className="absolute left-0 top-3 bottom-3 flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden" style={{ letterSpacing: '0.3em', gap: '0.05em', lineHeight: '1' }}>
            {Array.from({ length: 100 }, (_, i) => (
              <span key={i} style={{ transform: 'rotate(90deg)', display: 'block' }}>#</span>
            ))}
          </div>
          {/* Right border */}
          <div className="absolute right-0 top-3 bottom-3 flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden" style={{ letterSpacing: '0.3em', gap: '0.05em', lineHeight: '1' }}>
            {Array.from({ length: 100 }, (_, i) => (
              <span key={i} style={{ transform: 'rotate(90deg)', display: 'block' }}>#</span>
            ))}
          </div>

          <div className="relative px-2 py-4 sm:px-4 sm:py-4 md:px-6 md:py-6" style={{ background: 'transparent', fontFamily: 'var(--font-geist-mono), monospace' }}>
            {/* Input Section - At the top */}
            <div className="space-y-6 sm:space-y-5 mb-8 sm:mb-6">
              {/* 24H Volume Input */}
              <div className="w-full">
                <label className="block text-xs sm:text-xs uppercase tracking-[0.2em] text-white/70 mb-2 sm:mb-1.5" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                  24h Volume (USD)
                </label>
                <div className="relative bg-black border-2 border-white/50 p-3 sm:p-2.5" style={{ boxShadow: 'inset 0 0 10px rgba(0, 200, 248, 0.1)' }}>
                  <div className="flex items-center justify-between">
                    <input
                      type="text"
                      inputMode="decimal"
                      value={`$ ${formatNumber(volume)}`}
                      onChange={handleVolumeChange}
                      className="text-sm sm:text-base md:text-lg font-bold tracking-widest text-white bg-transparent border-none outline-none w-full"
                      style={{ fontFamily: 'var(--font-geist-mono), monospace' }}
                      aria-label="24h volume in USD"
                    />
                    <span className="text-[10px] sm:text-xs text-[#00c8f8] uppercase ml-2 whitespace-nowrap" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                      USD
                    </span>
                  </div>
                </div>
                <div className="mt-1.5">
                  <div className="h-1.5 bg-gray-900 w-full border border-white/20">
                    <div
                      className="h-full bg-[#00c8f8] transition-all duration-300"
                      style={{ width: `${volumePercent}%` }}
                    />
                  </div>
                  <div className="flex items-center justify-between text-[9px] sm:text-[10px] uppercase tracking-[0.15em] text-white/50 mt-0.5" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                    <span>$0</span>
                    <span>$1M</span>
                  </div>
                </div>
              </div>

              {/* User Token Amount Input */}
              <div className="w-full">
                <label className="block text-xs sm:text-xs uppercase tracking-[0.2em] text-white/70 mb-2 sm:mb-1.5" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                  Your $ICG Holdings
                </label>
                <div className="relative bg-black border-2 border-white/50 p-3 sm:p-2.5" style={{ boxShadow: 'inset 0 0 10px rgba(0, 200, 248, 0.1)' }}>
                  <div className="flex items-center justify-between">
                    <input
                      type="text"
                      inputMode="decimal"
                      value={`$ICG ${formatNumber(tokenAmount)}`}
                      onChange={handleTokenAmountChange}
                      className="text-sm sm:text-base md:text-lg font-bold tracking-widest text-white bg-transparent border-none outline-none w-full"
                      style={{ fontFamily: 'var(--font-geist-mono), monospace' }}
                      aria-label="Your token amount"
                    />
                  </div>
                </div>
                <div className="mt-2">
                  <div className="h-2 bg-gray-900 w-full border border-white/20">
                    <div
                      className="h-full bg-[#00c8f8] transition-all duration-300"
                      style={{ width: `${tokenSharePercent}%` }}
                    />
                  </div>
                  <div className="flex items-center justify-between text-[10px] sm:text-xs uppercase tracking-[0.15em] text-white/50 mt-1" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                    <span>0</span>
                    <span>1B (max)</span>
                  </div>
                </div>
              </div>
            </div>

            {/* Display Section - In the middle */}
            <div className="space-y-5 sm:space-y-4 mb-8 sm:mb-6">
              {/* Daily Rewards Pool */}
              <div className="flex flex-col sm:flex-row items-start sm:items-start sm:justify-between gap-2 sm:gap-0">
                <span className="text-xs sm:text-sm text-white/70 uppercase tracking-wider text-left" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                Daily ICP Distribution Pool:
                </span>
                <div className="flex flex-col items-start sm:items-end">
                  <span className="text-base sm:text-xl md:text-2xl font-bold text-[#00c8f8]" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                    {formatCurrency(dailyRewardsPool)}
                  </span>
                  <span className="text-xs sm:text-base text-green-500" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                    {formatSOL(dailyRewardsPool / icpPrice)} ICP
                  </span>
                </div>
              </div>
              
              {/* Your Daily Earnings */}
              <div className="flex flex-col sm:flex-row items-start sm:items-start sm:justify-between gap-2 sm:gap-0">
                <span className="text-xs sm:text-sm text-white/70 uppercase tracking-wider text-left" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                Your Daily ICP Earnings:
                </span>
                <div className="flex flex-col items-start sm:items-end">
                  <span className="text-base sm:text-xl md:text-2xl font-bold text-[#00c8f8]" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                    {formatCurrency(userDailyEarnings)}
                  </span>
                  <span className="text-xs sm:text-base text-green-500" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                    {formatSOL(userDailyEarningsSOL)} ICP
                  </span>
                </div>
              </div>
              
              {/* Monthly Projection */}
              <div className="flex flex-col sm:flex-row items-start sm:items-start sm:justify-between gap-2 sm:gap-0">
                <span className="text-xs sm:text-sm text-white/70 uppercase tracking-wider text-left" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                  Monthly Projection:
                </span>
                <div className="flex flex-col items-start sm:items-end">
                  <span className="text-base sm:text-xl md:text-2xl font-bold text-[#00c8f8]" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                    {formatCurrency(monthlyProjection)}
                  </span>
                  <span className="text-xs sm:text-base text-green-500" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
                    {formatSOL(monthlyProjectionSOL)} ICP
                  </span>
                </div>
              </div>
            </div>
            
            {/* Footer */}
            <div className="flex items-center justify-between text-[10px] sm:text-xs text-white/50 mt-4" style={{ fontFamily: 'var(--font-geist-mono), monospace' }}>
              <span className="text-left">* Calculations based on current trading volume and token holdings</span>
              <span className="text-right text-green-500">ICP: ${icpPrice.toFixed(2)}</span>
            </div>

            {/* <div
              className="mt-3 flex flex-col items-center justify-between gap-1.5 text-[0.65rem] sm:text-xs uppercase tracking-[0.3em] sm:flex-row sm:gap-3"
              style={{ fontFamily: 'var(--font-geist-mono), monospace' }}
            >
              <span className="text-white text-center sm:text-left">JOHNDOE JUST EARNED 11ICP</span>
              <span className="text-[#00c8f8] text-center sm:text-left">JOHNDOE JUST EARNED 11ICP</span>
            </div> */}
          </div>
        </div>
      </div>
    </section>
  );
}


