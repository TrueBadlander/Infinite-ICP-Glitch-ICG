"use client";

import Image from "next/image";
import { useEffect, useMemo, useState } from "react";
import { useGlitch } from "react-powerglitch";
import { RewardsSection } from "@/components/RewardsSection";
import { RewardsCalculator } from "@/components/RewardsCalculator";
import { WhyChoseSection } from "@/components/WhyChoseSection";
import { TokenomicsSection } from "@/components/TokenomicsSection";
import { EmissionConsole } from "@/components/EmissionConsole";

type TimeParts = {
  days: string;
  hours: string;
  minutes: string;
  seconds: string;
};

const socialLinks = [
  {
    label: "X",
    href: "https://x.com/icg",
    iconSrc: "/x.png",
  },
  {
    label: "Discord",
    href: "https://discord.com/invite/icg",
    iconSrc: "/discord.png",
  },
  {
    label: "Telegram",
    href: "https://t.me/icg",
    iconSrc: "/telegram.png",
  },
];

const leftDivider = "#".repeat(13);
const rightDivider = "#".repeat(12);

const formatTime = (value: number) => value.toString().padStart(2, "0");

// Store launch date in a way that persists
const getLaunchDate = (): Date => {
  if (typeof window !== "undefined") {
    const stored = localStorage.getItem("launchDate");
    if (stored) {
      return new Date(parseInt(stored));
    }
    // Set launch date to 10 seconds from now for testing
    const launchDate = new Date();
    launchDate.setSeconds(launchDate.getSeconds() + 10);
    localStorage.setItem("launchDate", launchDate.getTime().toString());
    return launchDate;
  }
  // Fallback for SSR
  const launchDate = new Date();
  launchDate.setSeconds(launchDate.getSeconds() + 10);
  return launchDate;
};

const getTimeParts = (): TimeParts => {
  const now = new Date();
  const launchDate = getLaunchDate();

  const distance = Math.max(launchDate.getTime() - now.getTime(), 0);
  const days = Math.floor(distance / (1000 * 60 * 60 * 24));
  const hours = Math.floor(
    (distance % (1000 * 60 * 60 * 24)) / (1000 * 60 * 60),
  );
  const minutes = Math.floor((distance % (1000 * 60 * 60)) / (1000 * 60));
  const seconds = Math.floor((distance % (1000 * 60)) / 1000);

  return {
    days: formatTime(days),
    hours: formatTime(hours),
    minutes: formatTime(minutes),
    seconds: formatTime(seconds),
  };
};

const rotatingMessages = [
  "YOU’LL KNOW WHEN IT HITS.BUT NOT HOW TO STOP IT",
  "THIS ISN'T A COUNTDOWN ITS A WARNING!",
  "WHAT BREAKS THE CHAIN FEEDS THE GLITCH",
];

export default function Home() {
  const [mounted, setMounted] = useState(false);
  const [currentMessageIndex, setCurrentMessageIndex] = useState(0);
  const [countdownComplete, setCountdownComplete] = useState(false);
  const [isEmissionCountdownZero, setIsEmissionCountdownZero] = useState(false);
  const [shouldShakeCarousel, setShouldShakeCarousel] = useState(false);
  const [timeLeft, setTimeLeft] = useState<TimeParts>(() => {
    // Initialize with default time (will be reset in useEffect)
    return {
      days: "00",
      hours: "00",
      minutes: "01",
      seconds: "00",
    };
  });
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

  // Create glitch instances for each countdown circle (4 circles: days, hours, minutes, seconds)
  const glitchDays = useGlitch({
    slice: {
      count: 5,
      velocity: 15,
    },
    shake: {
      velocity: 15,
      amplitudeX: 0.3,
      amplitudeY: 0.3,
    },
  });
  const glitchHours = useGlitch({
    slice: {
      count: 5,
      velocity: 15,
    },
    shake: {
      velocity: 15,
      amplitudeX: 0.3,
      amplitudeY: 0.3,
    },
  });
  const glitchMinutes = useGlitch({
    slice: {
      count: 5,
      velocity: 15,
    },
    shake: {
      velocity: 15,
      amplitudeX: 0.3,
      amplitudeY: 0.3,
    },
  });
  const glitchSeconds = useGlitch({
    slice: {
      count: 5,
      velocity: 15,
    },
    shake: {
      velocity: 15,
      amplitudeX: 0.3,
      amplitudeY: 0.3,
    },
  });

  const countdownGlitches = [
    glitchDays,
    glitchHours,
    glitchMinutes,
    glitchSeconds,
  ];

  useEffect(() => {
    setMounted(true);

    // Reset countdown timer - clear localStorage and set new launch date
    if (typeof window !== "undefined") {
      localStorage.removeItem("launchDate");
      localStorage.removeItem("countdownComplete");

      // Set launch date to 10 seconds from now for testing
      const launchDate = new Date();
      launchDate.setSeconds(launchDate.getSeconds() + 10);
      localStorage.setItem("launchDate", launchDate.getTime().toString());

      // Reset countdown complete state
      setCountdownComplete(false);
    }

    // Get initial time with reset launch date and update state
    const initialTime = getTimeParts();
    setTimeLeft(initialTime);

    console.log("Starting countdown timer. Initial time:", initialTime);

    const interval = setInterval(() => {
      const newTime = getTimeParts();
      setTimeLeft(newTime);

      // Check if countdown reached zero
      const reachedZero =
        newTime.days === "00" &&
        newTime.hours === "00" &&
        newTime.minutes === "00" &&
        newTime.seconds === "00";

      if (reachedZero) {
        console.log("Countdown reached zero! Showing other sections...");
        setCountdownComplete(true);
        if (typeof window !== "undefined") {
          localStorage.setItem("countdownComplete", "true");
        }
        clearInterval(interval);
      }
    }, 1000);
    return () => clearInterval(interval);
  }, []);

  useEffect(() => {
    // Randomize animation timings and keyframes for flicker-gradient titles
    const randomizeSweepAnimations = () => {
      const elements = document.querySelectorAll(".flicker-gradient");
      const animations = [
        "glitch-color-sweep-1",
        "glitch-color-sweep-2",
        "glitch-color-sweep-3",
        "glitch-color-sweep-4",
      ];

      elements.forEach((el) => {
        const duration = (1.5 + Math.random() * 1.0).toFixed(2) + "s"; // 1.5s to 2.5s
        const delay = (Math.random() * 1.0).toFixed(2) + "s"; // 0s to 1s
        const animationName =
          animations[Math.floor(Math.random() * animations.length)];

        (el as HTMLElement).style.setProperty("--sweep-duration", duration);
        (el as HTMLElement).style.setProperty("--sweep-delay", delay);
        (el as HTMLElement).style.setProperty(
          "--sweep-animation",
          animationName,
        );
      });
    };

    // Randomize on mount
    randomizeSweepAnimations();

    // Randomize every 3-5 seconds for continuous variation
    const randomizeInterval = setInterval(
      () => {
        randomizeSweepAnimations();
      },
      3000 + Math.random() * 2000,
    );

    return () => clearInterval(randomizeInterval);
  }, []);

  useEffect(() => {
    const messageInterval = setInterval(() => {
      setCurrentMessageIndex((prev) => (prev + 1) % rotatingMessages.length);
    }, 4000); // Change message every 4 seconds
    return () => clearInterval(messageInterval);
  }, []);

  const countdownItems = useMemo(
    () => [
      { label: "Days", value: timeLeft.days },
      { label: "Hours", value: timeLeft.hours },
      { label: "Minutes", value: timeLeft.minutes },
      { label: "Seconds", value: timeLeft.seconds },
    ],
    [timeLeft],
  );

  // Debug: Log current state
  if (typeof window !== "undefined" && mounted) {
    console.log(
      "Countdown complete:",
      countdownComplete,
      "Time left:",
      timeLeft,
    );
  }

  return (
    <div className="text-white overflow-x-hidden bg-black">
      {!countdownComplete && (
        <div className="w-full relative" key="hero-section">
          {/* Full-width background */}
          <div className="absolute inset-0" aria-hidden="true">
            <Image
              src="/HERO-BACKGROUD.gif"
              alt=""
              fill
              sizes="100vw"
              priority
              className="object-cover"
            />
            {/* Overlay for better text readability */}
            <div className="absolute inset-0 bg-black/30"></div>
          </div>

          {/* Constrained content */}
          <div className="mx-auto flex w-full max-w-5xl flex-col items-center text-center px-4 pt-4 pb-4 sm:pt-6 sm:pb-10 md:pt-8 md:pb-12 relative z-10">
            <div ref={glitch.ref}>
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

            <div className="mt-8 flex w-full flex-col items-center justify-center gap-2 sm:gap-3">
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
                  className="h-auto w-full max-w-lg md:max-w-xl max-h-12 sm:max-h-16 object-contain"
                  priority
                />
              </div>
              <p
                className="text-[#00c8f8] font-mono text-4xl font-bold sm:text-xl md:text-2xl tracking-[0.2em] uppercase"
                style={{
                  animation: "ticker-animate 3s ease-in-out infinite",
                  display: "inline-block",
                }}
              >
                [ICG]
              </p>
            </div>

            {/* Rotating message with glitch effect */}
            <div className="mt-6 sm:mt-8 flex w-full max-w-4xl items-center justify-center gap-1 sm:gap-3 md:gap-4 px-2 sm:px-4">
              <span className="text-xs sm:text-sm font-mono tracking-[0.1em] text-white whitespace-nowrap flex-shrink-0 hidden sm:inline">
                {leftDivider}
              </span>
              <span className="text-xs font-mono tracking-[0.1em] text-white whitespace-nowrap flex-shrink-0 sm:hidden">
                ####
              </span>
              <p
                className="glitch font-mono text-sm sm:text-base md:text-lg lg:text-xl uppercase tracking-[0.15em] sm:tracking-[0.2em] md:tracking-[0.25em] text-[#00c8f8] text-center leading-tight break-words sm:whitespace-nowrap flex-1 min-w-0"
                data-text={rotatingMessages[currentMessageIndex].toUpperCase()}
                key={currentMessageIndex}
              >
                {rotatingMessages[currentMessageIndex]}
              </p>
              <span className="text-xs sm:text-sm font-mono tracking-[0.1em] text-white whitespace-nowrap flex-shrink-0 hidden sm:inline">
                {rightDivider}
              </span>
              <span className="text-xs font-mono tracking-[0.1em] text-white whitespace-nowrap flex-shrink-0 sm:hidden">
                ####
              </span>
            </div>

            <div className="relative mt-0 sm:mt-12 w-full max-w-4xl mx-auto px-4 sm:px-0">
              <div className="absolute inset-0 bg-black/85"></div>
              <div className="relative pt-8 pb-4 sm:pt-8 grid w-full grid-cols-4 gap-2 sm:gap-4 md:gap-5 justify-items-center">
                {countdownItems.map((item, index) => (
                  <div
                    key={item.label}
                    className="space-y-2 sm:space-y-3 flex flex-col items-center"
                  >
                    <div
                      ref={countdownGlitches[index].ref}
                      className="relative flex items-center justify-center w-16 h-16 sm:w-24 sm:h-24 md:w-28 md:h-28 lg:w-32 lg:h-32 xl:w-36 xl:h-36 rounded-full border-2 sm:border-[5px] md:border-[6px] border-white bg-black overflow-hidden"
                    >
                      <p
                        className="glitch glitch-white text-2xl sm:text-4xl md:text-5xl lg:text-6xl xl:text-7xl uppercase tracking-[0.1em] sm:tracking-[0.3em] md:tracking-[0.45em] text-white text-center whitespace-nowrap leading-none"
                        style={{ fontFamily: "var(--font-counter), monospace" }}
                        data-text={item.value}
                        suppressHydrationWarning
                      >
                        {item.value}
                      </p>
                    </div>
                    <p
                      className="font-mono text-white text-center whitespace-nowrap leading-none text-xs sm:text-base md:text-lg lg:text-xl"
                      style={{
                        fontFamily: "var(--font-vt323)",
                        letterSpacing: "0.15em",
                        textTransform: "uppercase",
                      }}
                    >
                      {item.label}
                    </p>
                  </div>
                ))}
              </div>
            </div>

            {/* Social Media Links */}
            <div className=" flex justify-center gap-6 sm:gap-8 md:gap-10">
              {socialLinks.map((link) => (
                <a
                  key={link.label}
                  href={link.href}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="transition-transform bg-transparent hover:scale-110"
                  aria-label={link.label}
                >
                  <Image
                    src={link.iconSrc}
                    alt={link.label}
                    width={52}
                    height={52}
                    className="w-24 h-24 sm:w-32 sm:h-32"
                  />
                </a>
              ))}
            </div>
          </div>
        </div>
      )}

      {countdownComplete ? (
        <div
          className="mx-auto flex w-full max-w-[1280px] flex-col items-center text-center px-4 py-8 sm:py-10 md:py-12 space-y-8 sm:space-y-10 md:space-y-12 lg:space-y-12 xl:space-y-14 overflow-x-visible"
          key="main-sections"
        >
          <EmissionConsole
            countdownItems={countdownItems}
            onCountdownZero={setIsEmissionCountdownZero}
            onShakeTrigger={setShouldShakeCarousel}
          />
          <RewardsSection />
          <RewardsCalculator />
          <WhyChoseSection />
          <TokenomicsSection />
        </div>
      ) : null}
    </div>
  );
}
