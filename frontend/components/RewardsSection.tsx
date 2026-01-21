import Image from "next/image";
import { useEffect } from "react";
import { useGlitch } from "react-powerglitch";
import React from "react";

const loopSections = [
  {
    title: "HOW_IT_WORKS",
    titleHash: "## HOW_IT_WORKS ############",
    bullets: [
      "5% tax is collected from every buy and sell transaction",
      <span key="tax-split">Tax is split: <span className="text-green-500">4% converted to ICP, 1% burned from supply</span></span>,
      <span key="icp-distribution">Token canister distributes <span className="text-green-500">ICP to holders every 5 minutes</span></span>,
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
      "Continuous 1% burn reduces supply with every swap"
    ],
  },
];

export function RewardsSection() {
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
    <section className="mt-8 sm:mt-8 md:mt-10 lg:mt-20 xl:mt-24 w-full text-white relative overflow-x-visible pb-8 sm:pb-10 md:pb-12">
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
      <div className="absolute top-0 overflow-hidden font-mono text-white/30 whitespace-nowrap text-xs sm:text-sm z-0" style={{ letterSpacing: '0.3em', left: '50%', transform: 'translateX(-50%)', width: '100vw' }}>
        {"#".repeat(1000)}
      </div>
      
      <div className="relative z-10 mx-auto w-full max-w-[1280px] px-3 sm:px-4 md:px-6 lg:px-8 xl:px-12 pt-4 sm:pt-6 md:pt-8">
        <div className="text-left font-mono pt-2 sm:pt-3 md:pt-4">
          <div>
            <p ref={titleGlitch.ref} className="flicker-gradient font-mono text-4xl sm:text-4xl md:text-5xl lg:text-6xl xl:text-7xl uppercase tracking-[0.15em] sm:tracking-[0.25em] md:tracking-[0.3em] mb-2" data-text="AUTOMATIC ICP DISTRIBUTION">
              AUTOMATIC ICP DISTRIBUTION
            </p>
            <p className="mt-4 text-sm sm:text-lg md:text-xl text-white/80 leading-relaxed font-mono" style={{ fontFamily: "var(--font-geist-mono), monospace" }}>
            Every 5 minutes, holders receive ICP 
              <br className="hidden sm:block" />
              <span className="sm:hidden"> </span>
              automatically distributed to their wallets
            </p>
          </div>
        </div>

        <div className="relative mt-8 z-10 flex w-full flex-col gap-8 lg:flex-row lg:items-stretch lg:justify-between lg:gap-16">
          {/* SYSTEM.INFO - Right side on desktop */}
          <div className="flex relative z-10 w-full lg:w-[34%] lg:flex-shrink-0 lg:order-2 flex-col">
            {/* SYSTEM.INFO Card - replaces the animation on top */}
            <article className="relative p-4 sm:p-6 font-mono w-full mb-8 sm:mb-4" style={{ background: 'transparent' }}>
              {/* Top border with integrated title */}
              <div className="absolute top-0 left-[12px] right-[12px] flex items-center z-20 h-[18px] sm:h-[20px]">
                {/* Title on the left */}
                <span className="text-white/30 text-xl sm:text-lg md:text-xl lg:text-2xl xl:text-3xl font-mono whitespace-nowrap flex items-center gap-2" style={{ letterSpacing: "0.1em" }}>
                  <span className="inline-block bg-green-500 rounded-full w-4 h-4 sm:w-3 sm:h-3 md:w-4 md:h-4 lg:w-4 lg:h-4 xl:w-5 xl:h-5 animate-pulse"></span> <span className="text-[#00c8f8]">SYSTEM.INFO</span>
                </span>
                {/* Right hash segment - continues after title */}
                <span className="text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap flex-1 ml-2" style={{ letterSpacing: '0.3em' }}>
                  {"#".repeat(200)}
                </span>
              </div>

              {/* Bottom border */}
              <div className="absolute bottom-0 left-[12px] right-[12px] text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-10" style={{ letterSpacing: '0.3em' }}>
                {"#".repeat(200)}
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

              {/* Content */}
              <div className="relative z-10 pt-4 sm:pt-4 pb-3 sm:pb-4">
                <p className="leading-relaxed text-white text-left text-xl sm:text-lg md:text-xl lg:text-2xl" style={{ lineHeight: '1.5' }}>
                The $ICG token pioneered a revolutionary, fully on-chain reward system built directly into a custom ICRC implementation.

                </p>
              </div>
            </article>

            {/* ICP Image overlay - bottom section */}
            <div className="hidden md:block relative w-full h-[250px] sm:h-[300px] md:h-[350px] lg:h-[400px]">
              {/* Overlay: rightsidee.png covering the area */}
              <div className="absolute inset-0 bg-black z-10">
                <Image
                  src="/rightsidee.png"
                  alt="ICG system visualization"
                  fill
                  sizes="(max-width: 1024px) 100vw, 34vw"
                  className="object-contain"
                />
              </div>
            </div>
          </div>

          <div className="flex w-full flex-col space-y-2 sm:space-y-4 lg:w-[62%] lg:flex-shrink-0 lg:order-1 order-2">
            {loopSections.map((section) => (
              <article
                key={section.title}
                className="relative p-4 sm:p-6 font-mono w-full"
                style={{ background: 'transparent' }}
              >
                {/* Top border with integrated title */}
                <div className="absolute top-0 left-[12px] right-[12px] flex items-center z-20 h-[18px] sm:h-[20px]">
                  {/* Title on the left */}
                  <span className="text-white/30 text-xl sm:text-lg md:text-xl lg:text-2xl xl:text-3xl font-mono whitespace-nowrap" style={{ letterSpacing: "0.1em" }}>
                    ## {'>'}<span className="blink-underscore text-white">_</span> <span className="text-[#00c8f8]">{section.title}</span>
                  </span>
                  {/* Right hash segment - continues after title */}
                  <span className="text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap flex-1 ml-2" style={{ letterSpacing: '0.3em' }}>
                    {"#".repeat(200)}
                  </span>
                </div>

                {/* Bottom border */}
                <div className="absolute bottom-0 left-[12px] right-[12px] text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-10" style={{ letterSpacing: '0.3em' }}>
                  {"#".repeat(200)}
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

                {/* Content */}
                <div className="relative z-10 pt-4 sm:pt-6 pb-3 sm:pb-4">
                  {/* Bullet points styled like WhyChoseSection cards: normal case, relaxed leading, left aligned */}
                  <ul className="space-y-3 text-xl sm:text-lg md:text-xl lg:text-2xl text-white font-mono text-left">
                    {section.bullets.map((item, index) => (
                      <li key={typeof item === 'string' ? item : index} className="flex gap-1 items-baseline text-left">
                        <span className="text-[#00c8f8] text-xl sm:text-lg md:text-xl lg:text-2xl leading-none">{">"}</span>
                        <span className="leading-relaxed text-left" style={{ lineHeight: '1.5' }}>{item}</span>
                      </li>
                    ))}
                  </ul>
                </div>
              </article>
            ))}
          </div>
        </div>
      </div>
    </section>
  );
}

