type TickerProps = {
  messages: string[];
  speedSeconds?: number;
  ariaLabel?: string;
};

export function Ticker({ messages, speedSeconds = 30, ariaLabel = "status ticker" }: TickerProps) {
  if (!messages.length) return null;

  const doubled = [...messages, ...messages];

  return (
    <div className="ticker" role="marquee" aria-label={ariaLabel}>
      <div
        className="ticker-track"
        style={{ animationDuration: `${speedSeconds}s` }}
        aria-hidden="true"
      >
        {doubled.map((message, index) => (
          <span key={`ticker-${index}-${message}`} className="ticker-item">
            {message}
          </span>
        ))}
      </div>
    </div>
  );
}

