import { TerminalButton } from "@/components/ui/TerminalButton";
import { TerminalCard } from "@/components/ui/TerminalCard";
import { Ticker } from "@/components/ui/Ticker";

export default function Home() {
  const tickerMessages = [
    "JohnDoe just earned 11 ICP",
    "Wallet q7s...xp6 received 45 ICP",
    "Distribution round ready in 05:00",
    "Indexer balance synced with ICP ledger",
  ];

  return (
    <main className="content-container">
      <section className="section hero">
        <div className="hero-logo" />
        <h1 className="glitch-heading">Infinite ICP Glitch</h1>
        <p className="hero-subtitle">Earn $ICP rewards every 5 minutes just by holding $ICG</p>

        <div className="hero-terminal">
          <div className="hero-terminal__header">[ boot ] :: ./dfinity/loop_glitch --tick 5m</div>
          <div className="hero-terminal__grid">
            <div className="hero-terminal__status">
              <p>&gt; canister_status($ICG) = OK</p>
              <p>&gt; neuron_locked = false | cycle_timer = LIVE</p>
              <p>&gt; auto_distribute($ICP) :: ACTIVE [03:57]</p>
            </div>
            <div className="hero-terminal__metric">
              <span className="hero-terminal__metric-label">ICP Emission in</span>
              <span className="hero-terminal__countdown">00:05:00</span>
            </div>
            <div className="hero-terminal__fire">
              <div className="hero-fire" />
              <span className="hero-terminal__fire-label">Total_$ICG Burned</span>
              <span className="hero-terminal__fire-value">1,000,000,000 ICG</span>
            </div>
          </div>
          <div className="hero-terminal__footer">&gt; next interrupt scheduled // stay synced</div>
        </div>

        <div className="cta-row">
          <TerminalButton label="Get Started" sublabel="Docs coming soon" accent />
          <TerminalButton label="Chart" sublabel="Live data hookup next phase" />
          <TerminalButton label="Docs" sublabel="Architecture overview" />
          <TerminalButton label="ICPSwap" sublabel="External link placeholder" />
        </div>
      </section>

      <Ticker messages={tickerMessages} speedSeconds={28} />

      <section className="section section--ghost">
        <div className="terminal-grid">
          <TerminalCard title="BUILD_PHASE" subtitle="::01">
            <p>&gt; layout shell online</p>
            <p>&gt; hero visuals synced</p>
            <p>&gt; awaiting live data feed</p>
          </TerminalCard>
          <TerminalCard title="NEXT_STEPS" subtitle="::STRUCTURE" accent>
            <p>&gt; scaffold rewards + benefits blocks</p>
            <p>&gt; implement calculator UI</p>
            <p>&gt; add tokonomics grid + footer</p>
          </TerminalCard>
          <TerminalCard title="INTEGRATION" subtitle="::DATA">
            <p>&gt; connect indexer canister metrics</p>
            <p>&gt; subscribe to reward ticker events</p>
            <p>&gt; verify emission countdown accuracy</p>
          </TerminalCard>
        </div>
      </section>
    </main>
  );
}
