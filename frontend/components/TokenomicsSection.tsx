import Image from "next/image";
import { useGlitch } from "react-powerglitch";
import React from "react";

export function TokenomicsSection() {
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

    <section className="mt-0 pt-0 w-full bg-black text-white px-3 sm:px-4 md:px-6 pb-8 sm:pb-12 md:pb-16 font-mono relative">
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
      <div className="relative z-10 max-w-[1280px] mx-auto pt-0 -mt-8 sm:-mt-2">
        {/* HEADER WITH CONTRACT AND IMAGE */}
        <div className="relative z-10 flex flex-col md:flex-row gap-4 sm:gap-6 md:gap-8 items-stretch">
          {/* LEFT SIDE: Title, Description, and Contract - Extreme Left Aligned, Vertically Centered */}
          <div className="flex-1 pl-0 md:pl-0 flex flex-col pt-0">
            <h1 ref={titleGlitch.ref} className="flicker-gradient text-5xl sm:text-4xl md:text-5xl lg:text-6xl xl:text-8xl tracking-widest text-left pt-0 mt-0" data-text="TOKENOMICS">TOKENOMICS</h1>
            <p className="text-white mt-3 sm:mt-4 leading-relaxed text-base sm:text-xl md:text-xl text-left font-mono" style={{ fontFamily: "var(--font-geist-mono), monospace" }}>
            $ICG token is designed with a fair distribution model and sustainable reward mechanism.
            </p>           
            
            {/* CONTRACT BOX */}
            <div className="bg-black/60 border-dashed border-2 border-cyan-300 rounded-lg px-4 py-3 my-4 w-fit max-w-full" style={{ fontFamily: 'monospace' }}>
              <div className="text-cyan-300 font-bold tracking-widest text-xs border-b border-cyan-300 pb-1 mb-2 uppercase">
                Canister ID
              </div>
              <div className="text-xs text-cyan-100 truncate break-all">
                znv3FZt2HFAvzYf5LxZVyryh3mBXWuTRRng25gEZAjh
              </div>
              <div className="mt-2">
                <a 
                  href="#"
                  className="text-xs text-blue-400 underline hover:text-cyan-300 transition"
                  target="_blank" rel="noopener noreferrer"
                >
                  VERIFIED ON ICSCAN
                </a>
              </div>
            </div>
          </div>
          
          {/* RIGHT SIDE: ASCII Image - Large and Vertically Centered */}
          <div className="flex-1 w-full flex items-center justify-center">
            <Image src="/XC.gif" alt="" width={600} height={600} className="w-full h-full object-contain" loading="lazy" unoptimized />
          </div>
        </div>

        {/* THREE STATS ROW */}
        <div className="mt-12">
          <div className="grid grid-cols-1 md:grid-cols-3 gap-8">
            

            <div className="relative text-center text-sm sm:text-base md:text-[15px]">
              {/* Top border - dollar signs stretching to edges with label in center */}
              <div className="absolute top-0 left-0 right-0 flex items-center">
                <div className="flex-1">
                  <Image src="/horizontal.png" alt="" width={400} height={20} className="h-4 w-full object-cover" />
                </div>
                <div className="flex items-center gap-1 px-2">
                  <span className="text-white blink-brace text-base sm:text-lg md:text-xl lg:text-2xl">{`{`}</span>
                  <span className="text-cyan-300 text-xl sm:text-lg md:text-xl lg:text-2xl">TOTAL_SUPPLY</span>
                  <span className="text-white blink-brace text-base sm:text-lg md:text-xl lg:text-2xl">{`}`}</span>
                </div>
                <div className="flex-1">
                  <Image src="/horizontal.png" alt="" width={400} height={20} className="h-4 w-full object-cover" />
                </div>
              </div>
              
              {/* Bottom border */}
              <div className="absolute bottom-0 left-0 right-0 flex justify-center">
                <Image src="/horizontal.png" alt="" width={300} height={20} className="h-4 w-full max-w-full object-cover" />
              </div>
              
              {/* Vertical border left */}
              <div className="absolute left-0 top-6 bottom-4 flex items-center">
                <Image src="/vertical.png" alt="" width={20} height={200} className="w-4 h-full object-cover" />
              </div>
              
              {/* Vertical border right */}
              <div className="absolute right-0 top-6 bottom-4 flex items-center">
                <Image src="/vertical.png" alt="" width={20} height={200} className="w-4 h-full object-cover" />
              </div>
              
              {/* Content */}
              <div className="px-8 py-8 flex flex-col items-center justify-center min-h-[120px] gap-2">
                <p className="text-white text-2xl sm:text-2xl md:text-3xl lg:text-4xl">1,000,000,000</p>
                <p className="text-green-500 text-xl sm:text-xl md:text-xl font-mono">Fixed</p>
              </div>
            </div>

            {/* INITIAL LIQUIDITY */}
            <div className="relative text-center text-sm sm:text-base md:text-[15px]">
              {/* Top border - dollar signs stretching to edges with label in center */}
              <div className="absolute top-0 left-0 right-0 flex items-center">
                <div className="flex-1">
                  <Image src="/horizontal.png" alt="" width={400} height={20} className="h-4 w-full object-cover" />
                </div>
                <div className="flex items-center gap-1 px-2">
                  <span className="text-white blink-brace text-base sm:text-lg md:text-xl lg:text-2xl">{`{`}</span>
                  <span className="text-cyan-300 text-xl sm:text-lg md:text-xl lg:text-2xl">INITIAL_LIQUIDITY</span>
                  <span className="text-white blink-brace text-base sm:text-lg md:text-xl lg:text-2xl">{`}`}</span>
                </div>
                <div className="flex-1">
                  <Image src="/horizontal.png" alt="" width={400} height={20} className="h-4 w-full object-cover" />
                </div>
              </div>
              
              {/* Bottom border */}
              <div className="absolute bottom-0 left-0 right-0 flex justify-center">
                <Image src="/horizontal.png" alt="" width={300} height={20} className="h-4 w-full max-w-full object-cover" />
              </div>
              
              {/* Vertical border left */}
              <div className="absolute left-0 top-6 bottom-4 flex items-center">
                <Image src="/vertical.png" alt="" width={20} height={200} className="w-4 h-full object-cover" />
              </div>
              
              {/* Vertical border right */}
              <div className="absolute right-0 top-6 bottom-4 flex items-center">
                <Image src="/vertical.png" alt="" width={20} height={200} className="w-4 h-full object-cover" />
              </div>
              
              {/* Content */}
              <div className="px-8 py-8 flex flex-col items-center justify-center min-h-[120px] gap-2">
                <p className="text-white text-2xl sm:text-2xl md:text-3xl lg:text-4xl">100%</p>
                <p className="text-green-500 text-xl sm:text-xl md:text-xl font-mono">SneedLocked</p>
              </div>
            </div>

            {/* TAX */}
            <div className="relative text-center text-sm sm:text-base md:text-[15px]">
              {/* Top border - dollar signs stretching to edges with label in center */}
              <div className="absolute top-0 left-0 right-0 flex items-center">
                <div className="flex-1">
                  <Image src="/horizontal.png" alt="" width={400} height={20} className="h-4 w-full object-cover" />
                </div>
                <div className="flex items-center gap-1 px-2">
                  <span className="text-white blink-brace text-xl sm:text-xl md:text-2xl lg:text-3xl">{`{`}</span>
                  <span className="text-cyan-300 text-xl sm:text-xl md:text-2xl lg:text-3xl">TAX</span>
                  <span className="text-white blink-brace text-xl sm:text-xl md:text-2xl lg:text-3xl">{`}`}</span>
                </div>
                <div className="flex-1">
                  <Image src="/horizontal.png" alt="" width={400} height={20} className="h-4 w-full object-cover" />
                </div>
              </div>
              
              {/* Bottom border - long row */}
              <div className="absolute bottom-0 left-0 right-0 flex justify-center">
                <Image src="/horizontal.png" alt="" width={300} height={20} className="h-4 w-full max-w-full object-cover" />
              </div>
              
              {/* Vertical border left */}
              <div className="absolute left-0 top-6 bottom-4 flex items-center">
                <Image src="/vertical.png" alt="" width={20} height={200} className="w-4 h-full object-cover" />
              </div>
              
              {/* Vertical border right */}
              <div className="absolute right-0 top-6 bottom-4 flex items-center">
                <Image src="/vertical.png" alt="" width={20} height={200} className="w-4 h-full object-cover" />
              </div>
              
              {/* Content */}
              <div className="px-8 py-8 flex flex-col items-center justify-center min-h-[120px] gap-2">
                <p className="text-white text-2xl sm:text-2xl md:text-3xl lg:text-4xl">5%</p>
                <p className="text-green-500 text-xl sm:text-xl md:text-xl font-mono">4% Holders · 0.5% Burn · 0.5% RUNTIME </p>
              </div>
            </div>
          </div>
        </div>

        {/* BOTTOM TWO INFO BLOCKS */}
        <div className="flex flex-col md:flex-row gap-8 mt-20">
          {/* TRUE FAIR LAUNCH */}
          <div className="relative flex-1 text-sm sm:text-base md:text-[15px] leading-relaxed text-center min-h-[180px] sm:min-h-[200px] md:min-h-[220px] flex flex-col">
            {/* Top border - integrated with title on the left */}
            <div className="absolute top-0 left-[12px] right-[12px] flex items-center z-20 h-[18px] sm:h-[20px]">
              {/* Title on the left */}
              <span className="text-white text-xl sm:text-xl md:text-2xl lg:text-3xl font-mono whitespace-nowrap" style={{ letterSpacing: "0.1em" }}>
                <span className="text-white">$$ &gt;</span>
                <span className="text-white blink-brace">_</span> <span className="text-cyan-300">FAIR.LAUNCH.SEQUENCE</span>
              </span>
              {/* Right border segment - continues after title */}
              <div className="flex-1 ml-2">
                <Image src="/horizontal.png" alt="" width={400} height={20} className="h-4 w-full object-cover" />
              </div>
            </div>
            
            {/* Left vertical border - starts after top border (h-4 = 16px), ends before bottom border */}
            <div className="absolute left-0" style={{ top: '16px', bottom: '16px' }}>
              <div className="flex items-center h-full">
                <Image src="/vertical.png" alt="" width={20} height={200} className="w-4 h-full object-cover" />
              </div>
            </div>
            {/* Right vertical border - starts after top border, ends before bottom border */}
            <div className="absolute right-0" style={{ top: '16px', bottom: '16px' }}>
              <div className="flex items-center h-full">
                <Image src="/vertical.png" alt="" width={20} height={200} className="w-4 h-full object-cover" />
              </div>
            </div>
            {/* Bottom border */}
            <div className="absolute bottom-0 left-0 right-0">
              <Image src="/horizontal.png" alt="" width={400} height={20} className="h-4 w-full object-cover" />
            </div>
            
            <div className="px-4 sm:px-6 md:px-8 pt-8 pb-4 flex items-start justify-start h-full min-h-[140px] sm:min-h-[160px] md:min-h-[180px]">
              <p className="text-white text-left text-lg sm:text-xl md:text-lg lg:text-2xl leading-relaxed w-full">
              
              
              100% of the supply was made available at launch, with
no team allocation, no pre-sale, and no max wallet
limits. LP is SneedLocked. LP went live at a publicly
announced time, giving everyone the same entry window.
Additional safeguards were implemented to ensure fair access.

             
             
             
              </p>
            </div>
          </div>

          {/* AUTOMATIC DISTRIBUTION */}
          <div className="relative flex-1 text-sm sm:text-base md:text-[15px] leading-relaxed text-center min-h-[180px] sm:min-h-[200px] md:min-h-[220px] flex flex-col">
            {/* Top border - integrated with title on the left */}
            <div className="absolute top-0 left-[12px] right-[12px] flex items-center z-20 h-[18px] sm:h-[20px]">
              {/* Title on the left */}
              <span className="text-white text-xl sm:text-xl md:text-2xl lg:text-3xl font-mono whitespace-nowrap" style={{ letterSpacing: "0.1em" }}>
                <span className="text-white">$$ &gt;</span>
                <span className="text-white blink-brace">_</span> <span className="text-cyan-300 uppercase">Auto.Distribution.Burn</span>
              </span>
              {/* Right border segment - continues after title */}
              <div className="flex-1 ml-2">
                <Image src="/horizontal.png" alt="" width={400} height={20} className="h-4 w-full object-cover" />
              </div>
            </div>
            
            {/* Left vertical border - starts after top border (h-4 = 16px), ends before bottom border */}
            <div className="absolute left-0" style={{ top: '16px', bottom: '16px' }}>
              <div className="flex items-center h-full">
                <Image src="/vertical.png" alt="" width={20} height={200} className="w-4 h-full object-cover" />
              </div>
            </div>
            {/* Right vertical border - starts after top border, ends before bottom border */}
            <div className="absolute right-0" style={{ top: '16px', bottom: '16px' }}>
              <div className="flex items-center h-full">
                <Image src="/vertical.png" alt="" width={20} height={200} className="w-4 h-full object-cover" />
              </div>
            </div>
            {/* Bottom border */}
            <div className="absolute bottom-0 left-0 right-0">
              <Image src="/horizontal.png" alt="" width={400} height={20} className="h-4 w-full object-cover" />
            </div>
            
            <div className="px-4 sm:px-6 md:px-8 pt-8 pb-4 flex-col flex items-start justify-start h-full min-h-[140px] sm:min-h-[160px] md:min-h-[180px]">
              <p className="text-white text-left text-lg sm:text-xl md:text-lg lg:text-2xl leading-relaxed w-full">
              A 5% tax applies on every buy and sell swap. 0.5% is burned directly from $ICG supply. The remaining 4.5% is converted into ICP. 4% is auto-distributed to  holder wallets every 5 minutes, and 0.5% covers runtime.
              </p>
              <p className="glow-text text-left text-lg sm:text-xl md:text-lg lg:text-2xl leading-relaxed w-full">
                HODL $ICG :: <span className="text-green-500">EARN ICP</span> :: <span className="">SUPPLY ↓</span>
              </p>
            </div>
          </div>
        </div>

        {/* FOOTER */}
        <p className="text-center text-white/30 text-sm sm:text-base md:text-lg lg:text-xl mt-12 sm:mt-16 md:mt-20 lg:mt-24 font-mono tracking-[0.2em]">
          © 2025 Infinite ICP Glitch | $ICG Token
        </p>
      </div>
    </section>
  );
}
