"use client";

import Image from "next/image";
import { useEffect, useState, useRef } from "react";
import { useGlitch } from "react-powerglitch";
import { TopRecipientsCarousel } from "./TopRecipientsCarousel";
import { getDistributionTimerInfo, getTotalBurnedICG } from "@/lib/canister";

const bootLogs = [
  "canister_status($ICG) = RUNNING",
  "neuron_required = false | timer_tick = LIVE",
  "auto_distribute($ICP) :: ACTIVE [05:00]",
];

const navButtons = [
  { label: "Buy Now", href: "#", description: "Purchase $ICG tokens" },
  { label: "Chart", href: "#", description: "View price chart" },
  { label: "X", href: "https://x.com/icg", description: "Follow us on X" },
  { label: "Telegram", href: "https://t.me/icg", description: "Join our Telegram" },
];

const asciiDivider = "#".repeat(38);

type CountdownItem = {
  label: string;
  value: string;
};

type EmissionConsoleProps = {
  countdownItems: CountdownItem[];
  onCountdownZero?: (isZero: boolean) => void;
  onShakeTrigger?: (shouldShake: boolean) => void;
};

// Convert seconds to MM:SS format
const secondsToTimeFormat = (totalSeconds: number) => {
  const mins = Math.floor(totalSeconds / 60);
  const secs = totalSeconds % 60;

  return {
    minutes: mins.toString().padStart(2, "0"),
    seconds: secs.toString().padStart(2, "0"),
  };
};

export function EmissionConsole({ countdownItems, onCountdownZero, onShakeTrigger }: EmissionConsoleProps) {
  const [emissionTime, setEmissionTime] = useState(() => ({ minutes: "00", seconds: "00" }));
  const [mounted, setMounted] = useState(false);
  const [isCountdownZero, setIsCountdownZero] = useState(false);
  const [totalBurned, setTotalBurned] = useState<number>(0);
  const prevWasZeroRef = useRef(false);
  const glitch = useGlitch({
    slice: {
      count: 1,
      velocity: 2,
    },
    shake: {
      velocity: 2,
      amplitudeX: 0.05,
      amplitudeY: 0.05,
    },
  });

  useEffect(() => {
    setMounted(true);
    let interval: NodeJS.Timeout;
    let updateInterval: NodeJS.Timeout;

    // Fetch timer info from backend
    const fetchTimerInfo = async () => {
      try {
        console.log("[EmissionConsole] Fetching distribution timer info...");
        const timerInfo = await getDistributionTimerInfo();
        console.log("[EmissionConsole] Distribution timer info received:", {
          secondsRemaining: timerInfo.secondsRemaining,
          nextDistribution: timerInfo.nextDistributionTime,
          intervalMinutes: timerInfo.distributionIntervalMinutes,
          isRunning: timerInfo.isTimerRunning
        });
        
        // Update time based on seconds remaining
        const timeParts = secondsToTimeFormat(timerInfo.secondsRemaining);
        console.log("[EmissionConsole] Setting emission time to:", timeParts);
        setEmissionTime(timeParts);

        // Check if countdown reached zero
        const isZero = timerInfo.secondsRemaining === 0;
        
        // Detect transition from non-zero to zero (edge detection)
        if (isZero && !prevWasZeroRef.current) {
          // Countdown just hit zero - trigger glitch animation
          if (onShakeTrigger) {
            onShakeTrigger(true);
            // Reset glitch trigger after animation duration (10 seconds)
            setTimeout(() => {
              if (onShakeTrigger) {
                onShakeTrigger(false);
              }
            }, 10000);
          }
        }
        
        setIsCountdownZero(isZero);
        prevWasZeroRef.current = isZero;
        
        // If countdown hit zero, reset it after 10 seconds
        if (isZero && !prevWasZeroRef.current) {
          setTimeout(() => {
            setIsCountdownZero(false);
            prevWasZeroRef.current = false;
          }, 10000);
        }

        // Notify parent component
        if (onCountdownZero) {
          onCountdownZero(isZero);
        }
      } catch (error) {
        console.error("Error fetching distribution timer info:", error);
      }
    };

    // Initial fetch
    fetchTimerInfo();

    // Update countdown every second (client-side countdown between fetches)
    interval = setInterval(() => {
      setEmissionTime((prevTime) => {
        const totalSeconds = parseInt(prevTime.minutes) * 60 + parseInt(prevTime.seconds);
        if (totalSeconds <= 0) {
          // Countdown reached zero - trigger callbacks
          const wasNotZero = !prevWasZeroRef.current;
          if (wasNotZero) {
            console.log("[EmissionConsole] Client-side countdown hit zero!");
            
            // Trigger shake animation
            if (onShakeTrigger) {
              onShakeTrigger(true);
              setTimeout(() => {
                if (onShakeTrigger) {
                  onShakeTrigger(false);
                }
              }, 10000);
            }
            
            // Update state to trigger shake
            setIsCountdownZero(true);
            prevWasZeroRef.current = true;
            
            // Reset shake after 10 seconds
            setTimeout(() => {
              setIsCountdownZero(false);
              prevWasZeroRef.current = false;
            }, 10000);
            
            // Notify parent
            if (onCountdownZero) {
              onCountdownZero(true);
            }
          }
          return { minutes: "00", seconds: "00" };
        }
        return secondsToTimeFormat(totalSeconds - 1);
      });
    }, 1000);

    // Refresh from backend every 10 seconds to stay in sync
    updateInterval = setInterval(() => {
      fetchTimerInfo();
    }, 10000);

    return () => {
      clearInterval(interval);
      clearInterval(updateInterval);
    };
  }, [onCountdownZero, onShakeTrigger]);

  // Fetch total burned ICG
  useEffect(() => {
    const fetchBurnedAmount = async () => {
      try {
        console.log("[EmissionConsole] Fetching total burned ICG...");
        const burned = await getTotalBurnedICG();
        console.log("[EmissionConsole] Total burned ICG:", burned);
        setTotalBurned(burned);
      } catch (error) {
        console.error("Error fetching total burned ICG:", error);
      }
    };

    // Initial fetch
    fetchBurnedAmount();

    // Update every 60 seconds
    const burnedInterval = setInterval(fetchBurnedAmount, 60000);

    return () => clearInterval(burnedInterval);
  }, []);

  return (
    <section className="w-full text-white">
      <div className="relative overflow-hidden rounded-[24px] sm:rounded-[28px] md:rounded-[32px] lg:rounded-[36px] bg-black/80 px-4 py-4 sm:px-6 sm:py-6 md:px-8 md:py-8 text-left shadow-[0_20px_60px_rgba(0,0,0,0.85)] sm:shadow-[0_30px_100px_rgba(0,0,0,0.85)] lg:shadow-[0_40px_140px_rgba(0,0,0,0.85)]">
        {/* Animated background */}
        <div className="absolute inset-0 rounded-[24px] sm:rounded-[28px] md:rounded-[32px] lg:rounded-[36px] overflow-hidden" aria-hidden="true">
          <Image
            src="/HERO-BACKGROUD.gif"
            alt=""
            fill
            sizes="100vw"
            className="object-cover"
            loading="lazy"
            unoptimized
          />
        </div>
        <div className="absolute inset-0 bg-black/30 rounded-[24px] sm:rounded-[28px] md:rounded-[32px] lg:rounded-[36px]" />

        {/* Hero Section - Fills viewport on mobile, matches reference design */}
        <div className="relative z-10 font-mono sm:min-h-0 flex flex-col items-center pt-2 pb-4 sm:justify-center sm:block sm:pb-0 sm:pt-4">
          {/* Logo */}
          <div ref={glitch.ref} className="flex justify-center mb-3 sm:mb-4">
            <Image
              src="/logo.gif"
              alt="ICG infinity logo"
              width={200}
              height={100}
              className="h-auto w-40 sm:w-48"
              priority
              unoptimized
            />
          </div>

          {/* Title - "Infinite ICP Glitch" style */}
          <div className="mb-4 sm:mb-4 text-center px-4 sm:px-0">
            {/* Three separate images in three rows on mobile */}
            <div className="flex flex-col gap-1 sm:hidden">
              <Image
                src="/one.png"
                alt="Infinite"
                width={900}
                height={75}
                className="h-auto w-full max-w-[200px] mx-auto object-contain"
                priority
              />
              <Image
                src="/two.png"
                alt="ICP"
                width={940}
                height={30}
                className="h-auto w-full max-w-[120px] mx-auto object-contain"
                priority
              />
              <Image
                src="/three.png"
                alt="Glitch"
                width={900}
                height={75}
                className="h-auto w-full max-w-[200px] mx-auto object-contain"
                priority
              />
            </div>
            {/* Single image on larger screens */}
            <div className="hidden sm:block">
              <Image
                src="/INFINITE-ICP-GLITCH.png"
                alt="Infinite ICP Glitch"
                width={900}
                height={225}
                className="h-auto w-full max-w-sm mx-auto sm:max-w-xl max-h-12 sm:max-h-16 object-contain"
                priority
              />
            </div>
          </div>

          {/* Descriptive Text - Original color */}
          <p className="text-xl sm:text-lg md:text-xl mb-4 sm:mb-4 max-w-2xl mx-auto font-mono text-center px-4 text-white normal-case" style={{ fontFamily: "var(--font-geist-mono), monospace", textTransform: "none" }}>
          Earn <strong>ICP</strong> every 5 minutes directly to your wallet just by holding <strong>$ICG</strong>
          </p>

          {/* $ICG Ticker - Centered */}
          {/* <p className="text-[#00c8f8] font-mono text-lg sm:text-xl md:text-2xl tracking-[0.2em] uppercase mb-16 sm:mb-4 text-center">
            [ICG]
          </p> */}

          {/* Buy Button - Large and prominent */}
          <div className="mb-12 sm:mb-4 flex justify-center">
            {(() => {
              const buyButton = navButtons.find(btn => btn.label === "Buy Now");
              if (!buyButton) return null;
              return (
                <a
                  href={buyButton.href}
                  target={buyButton.href.startsWith("http") ? "_blank" : undefined}
                  rel={buyButton.href.startsWith("http") ? "noreferrer" : undefined}
                  className="group flex items-center justify-center border border-[#00ffff] w-auto px-12 py-4 sm:px-8 sm:py-3 md:px-10 md:py-4 shadow-[0_0_20px_rgba(0,255,255,0.6)] hover:shadow-[0_0_30px_rgba(0,255,255,0.9)] hover:scale-105 animate-pulse-glow transition bg-black"
                >
                  <span className="text-xl sm:text-lg md:text-xl lg:text-2xl uppercase tracking-[0.2em] text-[#00ffff] font-mono leading-none font-bold">
                    {buyButton.label}
                  </span>
                </a>
              );
            })()}
          </div>

          {/* Social Links - Bottom of hero section on mobile */}
          <div className="flex mb-16 flex-row gap-3 sm:flex-row gap-6 justify-center items-center sm:hidden px-1 w-full max-w-full overflow-hidden">
            {navButtons.filter(button => button.label !== "Buy Now").map((button) => (
              <a
                key={button.label}
                href={button.href}
                target={button.href.startsWith("http") ? "_blank" : undefined}
                rel={button.href.startsWith("http") ? "noreferrer" : undefined}
                className="group flex border border-[#00c8f8] transition hover:border-[#00c8f8] flex-shrink"
              >
                {/* Left turquoise block with >_ symbol - Hidden on mobile */}
                <div className="hidden bg-[#00c8f8] flex items-center justify-center px-1.5 py-1.5 min-w-[28px] sm:px-3 sm:min-w-[52px] sm:py-2">
                  <span className="text-black font-mono text-xs sm:text-base font-bold leading-none">
                    {">"}<span className="text-black blink-underscore">_</span>
                  </span>
                </div>
                {/* Right black block with text */}
                <div className="flex flex-col justify-center bg-black px-4 py-2.5 sm:px-3 sm:py-1.5 flex-1">
                  <span className="text-base sm:text-base md:text-xl uppercase tracking-[0.05em] sm:tracking-[0.2em] text-[#00c8f8] font-mono leading-none whitespace-nowrap">
                    {button.label}
                  </span>
                </div>
              </a>
            ))}
          </div>
        </div>

        {/* Console Cards Section - Below hero on mobile (requires scrolling), visible on larger screens */}
        <div className="relative z-10 font-mono mt-0 sm:mt-0">

          {/* Two Cards - Visible but below the fold on mobile (hero section fills viewport), always visible on larger screens */}
          <div className="grid gap-3 sm:gap-4 grid-cols-1 lg:grid-cols-[1fr_auto_1fr] font-mono w-full">
            {/* Left Component - Complete Rectangle */}
            <article
              className="relative px-3 py-2 sm:px-4 sm:py-2 md:px-5 md:py-3 w-full max-w-full"
              style={{ background: "transparent" }}
            >
              {/* Top border with inline boot text */}
              <div className="absolute top-0 left-[12px] right-[12px] flex items-center justify-center z-20 gap-1 sm:gap-2">
                <span
                  className="text-[8px] sm:text-[10px] text-white/30 font-mono overflow-hidden whitespace-nowrap flex-shrink min-w-0 text-left"
                  style={{ letterSpacing: "0.3em" }}
                >
                  {"#".repeat(6)}
                </span>
                <span className="mx-1 sm:mx-2 text-sm sm:text-sm lg:text-lg xl:text-xl tracking-[0.1em] sm:tracking-[0.18em] text-[#00c8f8] font-mono text-center break-words sm:whitespace-nowrap flex-shrink-0">
                  [ boot ] :: ./dfinity/loop_glitch --tick 5m
                </span>
                <span
                  className="text-[8px] sm:text-[10px] text-white/30 font-mono overflow-hidden whitespace-nowrap flex-shrink min-w-0 text-right"
                  style={{ letterSpacing: "0.3em" }}
                >
                  {"#".repeat(6)}
                </span>
              </div>
              {/* Bottom border - left segment */}
              <div className="absolute bottom-0 left-[8px] sm:left-[10px] md:left-[12px] text-[10px] sm:text-[11px] md:text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-10 bottom-border-left" style={{ letterSpacing: '0.3em' }}>
                {"#".repeat(100)}
              </div>
              {/* Bottom border - right segment */}
              <div className="absolute bottom-0 right-[8px] sm:right-[10px] md:right-[12px] text-[10px] sm:text-[11px] md:text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-10 bottom-border-right" style={{ letterSpacing: '0.3em' }}>
                {"#".repeat(100)}
              </div>
              {/* Countdown timer positioned in center of bottom hash border */}
              <div className="absolute bottom-0 left-0 right-0 flex items-center justify-center z-20 h-[18px] sm:h-[20px]">
                {mounted ? (
                  <p
                    className="glitch-countdown text-4xl sm:text-2xl md:text-3xl lg:text-4xl text-white whitespace-nowrap leading-none"
                    style={{ fontFamily: "var(--font-counter), 'Courier New', monospace", letterSpacing: '0.05em', position: 'relative', zIndex: 10 }}
                    data-text={`${emissionTime.minutes}:${emissionTime.seconds}`}
                  >
                    <span style={{ fontFamily: "var(--font-counter), monospace", display: 'inline-block', verticalAlign: 'baseline' }}>{emissionTime.minutes}</span>
                    <span style={{ fontFamily: "'Courier New', monospace", color: 'white', display: 'inline-block', verticalAlign: 'middle', lineHeight: '1em', fontSize: 'inherit', margin: '0 0.08em', position: 'relative', top: '-0.2em' }}>:</span>
                    <span style={{ fontFamily: "var(--font-counter), monospace", display: 'inline-block', verticalAlign: 'baseline' }}>{emissionTime.seconds}</span>
                  </p>
                ) : (
                  <p
                    className="glitch-countdown text-4xl sm:text-2xl md:text-3xl lg:text-4xl text-white whitespace-nowrap leading-none"
                    style={{ fontFamily: "var(--font-counter), 'Courier New', monospace", letterSpacing: '0.05em', position: 'relative', zIndex: 10 }}
                    data-text="00:00"
                  >
                    <span style={{ fontFamily: "var(--font-counter), monospace", display: 'inline-block', verticalAlign: 'baseline' }}>00</span>
                    <span style={{ fontFamily: "'Courier New', monospace", color: 'white', display: 'inline-block', verticalAlign: 'middle', lineHeight: '1em', fontSize: 'inherit', margin: '0 0.08em', position: 'relative', top: '-0.2em' }}>:</span>
                    <span style={{ fontFamily: "var(--font-counter), monospace", display: 'inline-block', verticalAlign: 'baseline' }}>00</span>
                  </p>
                )}
              </div>
              {/* Left border */}
              <div className="absolute left-0 top-[12px] bottom-[12px] flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden" style={{ letterSpacing: '0.3em', gap: '0.05em', lineHeight: '1' }}>
                {Array.from({ length: 100 }, (_, i) => (
                  <span key={i} style={{ transform: 'rotate(90deg)', display: 'block' }}>#</span>
                ))}
              </div>
              {/* Right border */}
              <div className="absolute right-0 top-[12px] bottom-[12px] flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden" style={{ letterSpacing: '0.3em', gap: '0.05em', lineHeight: '1' }}>
                {Array.from({ length: 100 }, (_, i) => (
                  <span key={i} style={{ transform: 'rotate(90deg)', display: 'block' }}>#</span>
                ))}
              </div>

              <div className="relative z-10 space-y-4 pt-6 pb-8">
                <div>
                  <ul className="mt-4 sm:mt-6 space-y-1.5 sm:space-y-2 lg:space-y-4 xl:space-y-5 text-xl sm:text-xl md:text-xl lg:text-2xl text-white font-mono">
                    {bootLogs.map((line, index) => (
                      <li key={`${line}-${index}`} className="flex gap-2">
                        <span className="text-[#00c8f8]">{">"}</span>
                        <span>{line}</span>
                      </li>
                    ))}
                  </ul>
                </div>

                {/* ICP EMISSION IN label */}
                <div className="mt-2 sm:mt-16 text-center">
                  <p className="text-xl sm:text-xl md:text-xl lg:text-2xl uppercase text-white font-mono">
                    ICP EMISSION IN
                  </p>
                </div>
              </div>
            </article>

            {/* Middle Separator */}
            <div className="hidden lg:block w-4"></div>

            {/* Right Component - Complete Rectangle */}
            <article
              className="relative px-3 py-2 sm:px-4 sm:py-2 md:px-5 md:py-3 text-center w-full max-w-full"
              style={{ background: "transparent" }}
            >
              {/* Top border - left segment */}
              <div className="absolute top-0 left-[12px] text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-30" style={{ letterSpacing: '0.3em', width: '30%' }}>
                {"#".repeat(50)}
              </div>
              {/* Top border - right segment */}
              <div className="absolute top-0 right-[12px] text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-30" style={{ letterSpacing: '0.3em', width: '30%' }}>
                {"#".repeat(50)}
              </div>
              {/* Bottom border - left segment */}
              <div className="absolute bottom-0 left-[8px] sm:left-[10px] md:left-[12px] text-[10px] sm:text-[11px] md:text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-10 bottom-border-left" style={{ letterSpacing: '0.3em' }}>
                {"#".repeat(100)}
              </div>
              {/* Bottom border - right segment */}
              <div className="absolute bottom-0 right-[8px] sm:right-[10px] md:right-[12px] text-[10px] sm:text-[11px] md:text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-10 bottom-border-right" style={{ letterSpacing: '0.3em' }}>
                {"#".repeat(100)}
              </div>
              {/* Bottom border text positioned at bottom center in the hash border gap - same as countdown timer */}
              <div className="absolute bottom-0 left-[50px] right-[50px] sm:left-[60px] sm:right-[60px] md:left-[80px] md:right-[80px] flex items-center justify-center z-20 h-[18px] sm:h-[20px]">
                <p 
                  className="text-white font-mono text-center whitespace-nowrap leading-none overflow-hidden" 
                  style={{ 
                    fontFamily: "var(--font-mono), monospace", 
                    position: 'relative', 
                    zIndex: 10,
                    fontSize: 'clamp(1.5rem, 1.5vw, 1.5rem)',
                    maxWidth: '100%',
                    letterSpacing: '0.2em'
                  }}
                >
                  {totalBurned.toLocaleString('en-US', { 
                    minimumFractionDigits: 0,
                    maximumFractionDigits: 0 
                  })}
                </p>
              </div>
              {/* Left border */}
              <div className="absolute left-[8px] sm:left-[10px] md:left-[12px] top-[12px] bottom-[12px] flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden" style={{ letterSpacing: '0.3em', gap: '0.05em', lineHeight: '1' }}>
                {Array.from({ length: 100 }, (_, i) => (
                  <span key={i} style={{ transform: 'rotate(90deg)', display: 'block' }}>#</span>
                ))}
              </div>
              {/* Right border */}
              <div className="absolute right-[8px] sm:right-[10px] md:right-[12px] top-[12px] bottom-[12px] flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden" style={{ letterSpacing: '0.3em', gap: '0.05em', lineHeight: '1' }}>
                {Array.from({ length: 100 }, (_, i) => (
                  <span key={i} style={{ transform: 'rotate(90deg)', display: 'block' }}>#</span>
                ))}
              </div>

              {/* Fire image and content */}
              <div className="relative z-10 space-y-4 pt-6 pb-8">
                {/* Fire image */}
                <div className="relative flex flex-col items-center justify-center space-y-2 px-4 sm:px-5 md:px-6">
                  <div className="relative h-56 w-64 sm:h-48 sm:w-56 md:h-56 md:w-64 -mt-10 sm:-mt-8 md:-mt-10" style={{ overflow: 'hidden' }}>
                    <Image
                      src="/FIRE.gif"
                      alt="Fire animation"
                      fill
                      sizes="256px"
                      className="object-contain scale-150 sm:scale-150 md:scale-[1.75]"
                      loading="lazy"
                      unoptimized
                    />
                  </div>
                </div>

                {/* TOTAL_$ICG BURNED label - positioned above bottom border like ICP EMISSION IN */}
                <div className="mt-4 sm:mt-6 text-center">
                  <p className="text-xl sm:text-xl md:text-xl lg:text-2xl uppercase text-white font-mono">
                    Total $ICG Burned
                  </p>
                </div>
              </div>
            </article>
          </div>

          {/* Navigation buttons - Hidden on mobile (social links shown above), visible on larger screens */}
          <div className="hidden sm:grid gap-3 sm:gap-4 grid-cols-1 sm:grid-cols-3 mt-8 sm:mt-8">
            {navButtons.filter(button => button.label !== "Buy Now").map((button) => (
              <a
                key={button.label}
                href={button.href}
                target={button.href.startsWith("http") ? "_blank" : undefined}
                rel={button.href.startsWith("http") ? "noreferrer" : undefined}
                className="group flex border border-[#00c8f8] transition hover:border-[#00c8f8]"
              >
                {/* Left turquoise block with >_ symbol */}
                <div className="bg-[#00c8f8] flex items-center justify-center px-3 py-2 min-w-[52px]">
                  <span className="text-black font-mono text-base font-bold leading-none">
                    {">"}<span className="text-black blink-underscore">_</span>
                  </span>
                </div>
                {/* Right black block with text */}
                <div className="flex flex-col justify-center bg-black px-3 py-1.5 flex-1">
                  <span className="text-base sm:text-lg md:text-xl uppercase tracking-[0.2em] text-[#00c8f8] font-mono leading-none">
                    {button.label}
                  </span>
                </div>
              </a>
            ))}
          </div>

          {/* Top Recipients Carousel */}
          <div className="mt-6 sm:mt-8 w-full overflow-hidden lg:overflow-visible">
            <TopRecipientsCarousel isCountdownZero={isCountdownZero} />
          </div>
        </div>
      </div>
    </section>
  );
}


