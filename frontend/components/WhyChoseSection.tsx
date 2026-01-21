import Image from "next/image";
import React from "react";
import { useGlitch } from "react-powerglitch";

type Feature = {
  icon: string;
  title: string;
  description: string | React.ReactNode;
  borderChar: "#";
  titlePrefix: string | React.ReactNode;
};

const systemSecureFeature: Feature = {
  icon: "•",
  title: "SYSTEM.SECURE",
  description: <>Canister audited and thoroughly tested. Token supply is permanently fixed. <strong className="text-green-500">The minting wallet has been black-holed.</strong> No backdoors. No hidden fees. Fully on-chain and community-owned. Transparent by design.</>,
  borderChar: "#",
  titlePrefix: <span className="inline-block bg-green-500 rounded-full w-3 h-3 mr-2 animate-pulse"></span>,
};

const features: Feature[] = [
  {
    icon: ">_",
    title: "5%_TAX_DISTRIBUTION",
    description: "Every buy and sell transaction contributes to the ICP distribution pool",
    borderChar: "#",
    titlePrefix: "## >",
  },
  {
    icon: "//",
    title: "FAIR_LAUNCH",
    description: <><span className="text-green-500">No pre-sale, No team tokens</span>, Liquidity is <span className="text-green-500">SneedLocked</span>. A <span className="text-green-500">public launch countdown</span> ensured equal access.</>,
    borderChar: "#",
    titlePrefix: "## >",
  },
  
  {
    icon: "[]",
    title: "AUTO_DISTRIBUTION_SYS",
    description: "ICP is automatically distributed to wallets every 5 minutes.",
    borderChar: "#",
    titlePrefix: "## >",
  },
  {
    icon: "[]",
    title: "PASSIVE_ICP_EARNINGS",
    description: "Earn ICP passively just by holding $ICG in your wallet.",
    borderChar: "#",
    titlePrefix: "## >",
  },


  
  {
    icon: "•",
    title: "REWARD.MECHANISM",
    description: "ICP is distributed to $ICG holder wallets every 5 minutes via automated canister execution. No claims. No staking ",
    borderChar: "#",
    titlePrefix: <span className="inline-block bg-green-500 rounded-full w-3 h-3 mr-2 animate-pulse"></span>,
  },
  {
    icon: "•",
    title: "COMMUNITY.OWNED",
    description: <>$ICG is fully community-owned with no team allocation, no pre-sale, and no max wallet limits. The token supply is permanently fixed, liquidity is <span className="text-green-500">SneedLocked</span>. </>,
    borderChar: "#",
    titlePrefix: <span className="inline-block bg-green-500 rounded-full w-3 h-3 mr-2 animate-pulse"></span>,
  },
];

export function WhyChoseSection() {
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
        {/* First row: Title + Intro on left, SYSTEM.SECURE card on right (desktop only) */}
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4 sm:gap-5 md:gap-6 mb-4 sm:mb-5 md:mb-6 mt-4 sm:mt-6 md:mt-8">
          {/* Left column: Title and Intro */}
          <div className="text-left font-mono pt-2 sm:pt-3 md:pt-4">
            <h2 ref={titleGlitch.ref} className="flicker-gradient text-4xl sm:text-4xl md:text-5xl lg:text-6xl xl:text-7xl uppercase tracking-[0.15em] sm:tracking-[0.25em] md:tracking-[0.3em] mb-2" data-text="Why Choose $ICG?">
              Why Choose $ICG?
            </h2>
            <p className="mt-4 text-sm sm:text-lg md:text-xl text-white/80 leading-relaxed font-mono" style={{ fontFamily: "var(--font-geist-mono), monospace" }}>
            The $ICG token offers unique on-chain features designed to reward holders and enforce a fair and transparent system.
            </p>
          </div>
          
          {/* Right column: SYSTEM.SECURE card (desktop only) */}
          <div className="hidden md:flex items-start h-full">
            <div className="w-full">
              <FeatureBox feature={systemSecureFeature} />
            </div>
          </div>
        </div>

        {/* SYSTEM.SECURE - After descriptive text on mobile only */}
        <div className="mb-16 mt-8 sm:mb-5 md:mb-6 md:hidden">
          <FeatureBox feature={systemSecureFeature} />
        </div>

        {/* Remaining cards in 2-column grid */}
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4 sm:gap-5 md:gap-6 mb-8 sm:mb-10 md:mb-12">
          {features.map((feature, index) => (
            <div key={index} className={
              index === 4 || index === 5 ? "mt-6 sm:mt-8 md:mt-10" : 
              ""
            }>
              <FeatureBox feature={feature} />
            </div>
          ))}
        </div>
      </div>

      {/* Bottom hash border - full width, touching edges */}
      <div className="absolute bottom-4 sm:bottom-6 md:bottom-8 overflow-hidden font-mono text-white/30 whitespace-nowrap text-xs sm:text-sm z-0" style={{ letterSpacing: '0.3em', left: '50%', transform: 'translateX(-50%)', width: '100vw' }}>
        {"#".repeat(1000)}
      </div>
    </section>
  );
}

function FeatureBox({ feature }: { feature: Feature }) {
  const borderChar = feature.borderChar;
  
  return (
    <article className="relative p-3 py-1 sm:p-4 sm:py-1 md:p-5 md:py-2 font-mono bg-transparent h-full">
      {/* Top border with integrated title on the left */}
      <div className="absolute top-0 left-[12px] right-[12px] flex items-center z-20 h-[18px] sm:h-[20px]">
        {/* Title on the left */}
        <span className="text-white/30 text-xl sm:text-lg md:text-xl lg:text-2xl xl:text-3xl font-mono whitespace-nowrap" style={{ letterSpacing: "0.1em" }}>
          {typeof feature.titlePrefix === 'string' ? (
            <>
              {feature.titlePrefix}<span className="blink-underscore text-white">_</span> <span className="text-[#00c8f8]">{feature.title}</span>
            </>
          ) : (
            <>
              {feature.titlePrefix} <span className="text-[#00c8f8]">{feature.title}</span>
            </>
          )}
        </span>
        {/* Right hash segment - continues after title */}
        <span className="text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap flex-1 ml-2" style={{ letterSpacing: '0.3em' }}>
          {borderChar.repeat(200)}
        </span>
      </div>
      
      {/* Bottom border */}
      <div className="absolute bottom-0 left-[12px] right-[12px] text-[12px] text-white/30 font-mono overflow-hidden whitespace-nowrap z-10" style={{ letterSpacing: '0.3em' }}>
        {borderChar.repeat(200)}
      </div>
      {/* Left border */}
      <div className="absolute left-0 top-[12px] bottom-[12px] flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden" style={{ letterSpacing: '0.3em', gap: '0.05em', lineHeight: '1' }}>
        {Array.from({ length: 100 }, (_, i) => (
          <span key={i} style={{ transform: 'rotate(90deg)', display: 'block' }}>{borderChar}</span>
        ))}
      </div>
      {/* Right border */}
      <div className="absolute right-0 top-[12px] bottom-[12px] flex flex-col items-center justify-start text-[12px] text-white/30 font-mono overflow-hidden" style={{ letterSpacing: '0.3em', gap: '0.05em', lineHeight: '1' }}>
        {Array.from({ length: 100 }, (_, i) => (
          <span key={i} style={{ transform: 'rotate(90deg)', display: 'block' }}>{borderChar}</span>
        ))}
      </div>

      {/* Content */}
      <div className="relative z-10 pt-6 sm:pt-6 md:pt-8 pb-2 sm:pb-3">
        <p className="leading-relaxed text-white text-left text-xl sm:text-lg md:text-xl lg:text-2xl" style={{ lineHeight: '1.5' }}>
          {feature.description}
        </p>
      </div>
    </article>
  );
}
