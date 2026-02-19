import Image from "next/image";
import { useEffect, useState } from "react";
import { useGlitch } from "react-powerglitch";
import React from "react";

const loopSections = [
  {
    title: "HOW_IT_WORKS",
    titleHash: "## HOW_IT_WORKS ############",
    bullets: [
      "5% tax is collected from every buy and sell swap",
      <span key="tax-split">
        Tax is split:{" "}
        <span className="text-green-500">
          4.5% converted to ICP(4% rewards + 0.5% runtime), 0.5% burned from $ICG supply
        </span>
      </span>,
      <span key="icp-distribution">
        Token canister distributes{" "}
        <span className="text-green-500">ICP to holders every 5 minutes</span>
      </span>,
      "Rewards are proportional to your token holdings",
    ],
  },
  {
    title: "BENEFITS",
    titleHash: "## BENEFITS ###############################################",
    bullets: [
      "Earn passive ICP income just by holding $ICG",
      "No claiming required — rewards flow automatically",
      "Frequent 5-minute distribution cycles",
      "Higher trading volume drives higher rewards",
      "Continuous 0.5% burn reduces supply with every swap",
    ],
  },
];

export function RewardsSection() {
  const [isSellBufferExpanded, setIsSellBufferExpanded] = useState(false);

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

  return (
    <section className="mt-8 sm:mt-8 md:mt-10 lg:mt-20 xl:mt-24 w-full text-white relative overflow-x-visible pb-0">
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
      {/* Top hash border - full width, touching edges */}
      <div
        className="absolute top-0 overflow-hidden font-mono text-white/30 whitespace-nowrap text-xs sm:text-sm z-0"
        style={{
          letterSpacing: "0.3em",
          left: "50%",
          transform: "translateX(-50%)",
          width: "100vw",
        }}
      >
        {"#".repeat(1000)}
      </div>

      <div className="relative z-10 mx-auto w-full max-w-7xl px-3 sm:px-4 md:px-6 lg:px-8 xl:px-12 pt-4 sm:pt-6 md:pt-8">
        {/* First row: Title + Intro on left, SYSTEM.INFO card on right (desktop only) */}
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4 sm:gap-5 md:gap-6 mb-4 sm:mb-5 md:mb-6 mt-4 sm:mt-6 md:mt-8">
          {/* Left column: Title and Intro */}
          <div className="text-left font-mono pt-2 sm:pt-3 md:pt-4">
            <div>
              <p
                ref={titleGlitch.ref}
                className="flicker-gradient font-mono text-4xl sm:text-4xl md:text-5xl lg:text-7xl xl:text-6xl uppercase tracking-[0.15em] sm:tracking-[0.25em] md:tracking-[0.3em] mb-2"
                data-text="AUTOMATIC ICP DISTRIBUTION"
              >
                AUTOMATIC ICP DISTRIBUTION
              </p>
              <p
                className="mt-4 text-sm sm:text-lg md:text-xl text-white/80 leading-relaxed font-mono"
                style={{ fontFamily: "var(--font-geist-mono), monospace" }}
              >
                Every 5 minutes, holders receive ICP automatically distributed
                to their wallets
              </p>
            </div>
          </div>

          {/* Right column: SYSTEM.INFO card (desktop only) */}
          <div className="hidden md:flex ml-16 items-start h-full">
            <div className="w-full">
              <article
                className="relative p-4 sm:p-6 font-mono w-full"
                style={{ background: "transparent" }}
              >
                {/* Top border with integrated title */}
                <div className="absolute top-0 left-3 right-3 flex items-center z-20 h-4 sm:h-5">
                  {/* Title on the left */}
                  <span
                    className="text-white/30 text-xl sm:text-lg md:text-xl lg:text-2xl xl:text-3xl font-mono whitespace-nowrap flex items-center gap-2"
                    style={{ letterSpacing: "0.1em" }}
                  >
                    <span className="inline-block bg-green-500 rounded-full w-4 h-4 sm:w-3 sm:h-3 md:w-4 md:h-4 lg:w-4 lg:h-4 xl:w-5 xl:h-5 animate-pulse"></span>{" "}
                    <span className="text-[#00c8f8]">SYSTEM.INFO</span>
                  </span>
                  {/* Right hash segment - continues after title */}
                  <span
                    className="text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap flex-1 ml-2"
                    style={{ letterSpacing: "0.3em" }}
                  >
                    {"#".repeat(200)}
                  </span>
                </div>

                {/* Bottom border */}
                <div
                  className="absolute bottom-0 left-3 right-3 text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-10"
                  style={{ letterSpacing: "0.3em" }}
                >
                  {"#".repeat(200)}
                </div>
                {/* Left border */}
                <div
                  className="absolute left-0 top-3 bottom-3 flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden"
                  style={{
                    letterSpacing: "0.3em",
                    gap: "0.05em",
                    lineHeight: "1",
                  }}
                >
                  {Array.from({ length: 100 }, (_, i) => (
                    <span
                      key={i}
                      style={{ transform: "rotate(90deg)", display: "block" }}
                    >
                      #
                    </span>
                  ))}
                </div>
                {/* Right border */}
                <div
                  className="absolute right-0 top-3 bottom-3 flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden"
                  style={{
                    letterSpacing: "0.3em",
                    gap: "0.05em",
                    lineHeight: "1",
                  }}
                >
                  {Array.from({ length: 100 }, (_, i) => (
                    <span
                      key={i}
                      style={{ transform: "rotate(90deg)", display: "block" }}
                    >
                      #
                    </span>
                  ))}
                </div>

                {/* Content */}
                <div className="relative z-10 pt-4 sm:pt-4 pb-3 sm:pb-4">
                  <p
                    className="leading-relaxed text-white text-left text-xl sm:text-lg md:text-xl lg:text-2xl"
                    style={{ lineHeight: "1.5" }}
                  >
                    The $ICG token pioneered a revolutionary, fully on-chain
                    reward system built directly into a custom ICRC
                    implementation.
                  </p>
                </div>
              </article>
            </div>
          </div>
        </div>

        {/* SYSTEM.INFO - After descriptive text on mobile only */}
        <div className="mb-16 mt-8 sm:mb-5 md:mb-6 md:hidden">
          <article
            className="relative p-4 sm:p-6 font-mono w-full"
            style={{ background: "transparent" }}
          >
            {/* Top border with integrated title */}
            <div className="absolute top-0 left-3 right-3 flex items-center z-20 h-4 sm:h-5">
              {/* Title on the left */}
              <span
                className="text-white/30 text-xl sm:text-lg md:text-xl lg:text-2xl xl:text-3xl font-mono whitespace-nowrap flex items-center gap-2"
                style={{ letterSpacing: "0.1em" }}
              >
                <span className="inline-block bg-green-500 rounded-full w-4 h-4 sm:w-3 sm:h-3 md:w-4 md:h-4 lg:w-4 lg:h-4 xl:w-5 xl:h-5 animate-pulse"></span>{" "}
                <span className="text-[#00c8f8]">SYSTEM.INFO</span>
              </span>
              {/* Right hash segment - continues after title */}
              <span
                className="text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap flex-1 ml-2"
                style={{ letterSpacing: "0.3em" }}
              >
                {"#".repeat(200)}
              </span>
            </div>

            {/* Bottom border */}
            <div
              className="absolute bottom-0 left-3 right-3 text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-10"
              style={{ letterSpacing: "0.3em" }}
            >
              {"#".repeat(200)}
            </div>
            {/* Left border */}
            <div
              className="absolute left-0 top-3 bottom-3 flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden"
              style={{ letterSpacing: "0.3em", gap: "0.05em", lineHeight: "1" }}
            >
              {Array.from({ length: 100 }, (_, i) => (
                <span
                  key={i}
                  style={{ transform: "rotate(90deg)", display: "block" }}
                >
                  #
                </span>
              ))}
            </div>
            {/* Right border */}
            <div
              className="absolute right-0 top-3 bottom-3 flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden"
              style={{ letterSpacing: "0.3em", gap: "0.05em", lineHeight: "1" }}
            >
              {Array.from({ length: 100 }, (_, i) => (
                <span
                  key={i}
                  style={{ transform: "rotate(90deg)", display: "block" }}
                >
                  #
                </span>
              ))}
            </div>

            {/* Content */}
            <div className="relative z-10 pt-4 sm:pt-4 pb-3 sm:pb-4">
              <p
                className="leading-relaxed text-white text-left text-xl sm:text-lg md:text-xl lg:text-2xl"
                style={{ lineHeight: "1.5" }}
              >
                The $ICG token pioneered a revolutionary, fully on-chain reward
                system built directly into a custom ICRC implementation.
              </p>
            </div>
          </article>
        </div>

        {/* HOW_IT_WORKS and BENEFITS boxes in 2-column grid */}
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4 sm:gap-5 md:gap-6 mb-8 sm:mb-10 md:mb-12">
          {loopSections.map((section) => (
            <article
              key={section.title}
              className="relative p-4 sm:p-6 font-mono w-full"
              style={{ background: "transparent" }}
            >
              {/* Top border with integrated title */}
              <div className="absolute top-0 left-3 right-3 flex items-center z-20 h-4 sm:h-5">
                {/* Title on the left */}
                <span
                  className="text-white/30 text-xl sm:text-lg md:text-xl lg:text-2xl xl:text-3xl font-mono whitespace-nowrap"
                  style={{ letterSpacing: "0.1em" }}
                >
                  ## {">"}
                  <span className="blink-underscore text-white">_</span>{" "}
                  <span className="text-[#00c8f8]">{section.title}</span>
                </span>
                {/* Right hash segment - continues after title */}
                <span
                  className="text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap flex-1 ml-2"
                  style={{ letterSpacing: "0.3em" }}
                >
                  {"#".repeat(200)}
                </span>
              </div>

              {/* Bottom border */}
              <div
                className="absolute bottom-0 left-3 right-3 text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-10"
                style={{ letterSpacing: "0.3em" }}
              >
                {"#".repeat(200)}
              </div>
              {/* Left border */}
              <div
                className="absolute left-0 top-3 bottom-3 flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden"
                style={{
                  letterSpacing: "0.3em",
                  gap: "0.05em",
                  lineHeight: "1",
                }}
              >
                {Array.from({ length: 100 }, (_, i) => (
                  <span
                    key={i}
                    style={{ transform: "rotate(90deg)", display: "block" }}
                  >
                    #
                  </span>
                ))}
              </div>
              {/* Right border */}
              <div
                className="absolute right-0 top-3 bottom-3 flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden"
                style={{
                  letterSpacing: "0.3em",
                  gap: "0.05em",
                  lineHeight: "1",
                }}
              >
                {Array.from({ length: 100 }, (_, i) => (
                  <span
                    key={i}
                    style={{ transform: "rotate(90deg)", display: "block" }}
                  >
                    #
                  </span>
                ))}
              </div>

              {/* Content */}
              <div className="relative z-10 pt-4 sm:pt-6 pb-3 sm:pb-4">
                {/* Bullet points styled like WhyChoseSection cards: normal case, relaxed leading, left aligned */}
                <ul className="space-y-3 text-xl sm:text-lg md:text-xl lg:text-2xl text-white font-mono text-left">
                  {section.bullets.map((item, index) => (
                    <li
                      key={typeof item === "string" ? item : index}
                      className="flex gap-1 items-baseline text-left"
                    >
                      <span className="text-[#00c8f8] text-xl sm:text-lg md:text-xl lg:text-2xl leading-none">
                        {">"}
                      </span>
                      <span
                        className="leading-relaxed text-left"
                        style={{ lineHeight: "1.5" }}
                      >
                        {item}
                      </span>
                    </li>
                  ))}
                </ul>
              </div>
            </article>
          ))}
        </div>

        {/* SELL BUFFER Rule - Card */}
        <div className="mt-12 mb-8">
          <article
            className="relative p-2 sm:p-2 font-mono w-full cursor-pointer transition-all duration-300"
            style={{
              background: "rgba(0, 200, 150, 0.25)",
              backdropFilter: "blur(20px)",
              border: "2px dashed rgba(0, 200, 150, 0.9)",
            }}
            onClick={() => setIsSellBufferExpanded(!isSellBufferExpanded)}
          >
            {/* Content */}
            <div className="relative z-10">
              {/* Collapsed state (default) */}
              {!isSellBufferExpanded && (
                <>
                  {/* Title */}
                  <div className="flex items-center gap-1 sm:gap-2 mb-2 sm:mb-4">
                    <span className="inline-block bg-white rounded-full w-2 h-2 sm:w-3 sm:h-3 animate-pulse"></span>
                    <span
                      className="text-white text-xl sm:text-lg md:text-xl lg:text-2xl font-mono"
                      style={{ letterSpacing: "0.05em" }}
                    >
                      <span className="text-[#00c8f8]">SYSTEM.RULE ::</span>{" "}
                      <span
                        className="text-white text-xl sm:text-lg md:text-xl lg:text-2xl font-mono leading-tight"
                        style={{ letterSpacing: "0.02em" }}
                      >
                        SELL needs{" "}
                        <span
                          className="text-green-500"
                          style={{
                            textShadow:
                              "0 0 10px rgba(34, 197, 94, 0.8), 0 0 20px rgba(34, 197, 94, 0.5), 0 0 30px rgba(34, 197, 94, 0.3)",
                          }}
                        >
                          +5% $ICG
                        </span>{" "}
                        buffer (100→105)
                      </span>
                    </span>
                    <span className="text-white/70 text-base sm:text-xl ml-auto font-bold">
                      [click]
                    </span>
                  </div>
                </>
              )}

              {/* Expanded state */}
              {isSellBufferExpanded && (
                <>
                  {/* Title */}
                  <div className="flex items-center gap-1 sm:gap-2 mb-2 sm:mb-4">
                    <span className="inline-block bg-white rounded-full w-2 h-2 sm:w-3 sm:h-3 animate-pulse"></span>
                    <span
                      className="text-white text-xl sm:text-lg md:text-xl lg:text-2xl font-mono leading-tight"
                      style={{ letterSpacing: "0.02em" }}
                    >
                      <span className="text-[#00c8f8]">
                        SYSTEM.RULE :: SELL BUFFER
                      </span>
                    </span>
                    <span className="text-white/70 text-base sm:text-xl ml-auto font-bold">
                      [i]
                    </span>
                  </div>
                  <p className="text-xl sm:text-lg md:text-xl lg:text-2xl text-white font-mono text-left leading-relaxed">
                    SELL swaps deduct 5% tax on top of your input amount. To
                    sell X, hold X + 5% $ICG (100→105) — or sell ~95% of your
                    balance. If not, the swap fails:{" "}
                    <span className="text-red-100 font-bold">
                      Insufficient balance
                    </span>
                  </p>
                </>
              )}
            </div>
          </article>
        </div>
      </div>
    </section>
  );
}
