"use client";

import { useEffect, useState } from "react";
import { getRecentSnapshots, TopRecipient } from "@/lib/canister";

// Format principal address to show first and last few characters
const formatPrincipal = (principal: string, startChars: number = 6, endChars: number = 4): string => {
  if (principal.length <= startChars + endChars) {
    return principal;
  }
  return `${principal.slice(0, startChars)}...${principal.slice(-endChars)}`;
};

// Format ICP amount
const formatICP = (amount: number): string => {
  if (amount >= 1000) {
    return `${(amount / 1000).toFixed(2)}K ICP`;
  }
  // Show 4 decimal places for small amounts to differentiate recipients
  if (amount < 1) {
    return `${amount.toFixed(4)} ICP`;
  }
  return `${amount.toFixed(2)} ICP`;
};

type TopRecipientsCarouselProps = {
  isCountdownZero?: boolean;
};

export function TopRecipientsCarousel({ isCountdownZero = false }: TopRecipientsCarouselProps) {
  const [recipients, setRecipients] = useState<TopRecipient[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);


  useEffect(() => {
    async function fetchRecipients() {
      try {
        setLoading(true);
        setError(null);
        const data = await getRecentSnapshots(); // Get top recipients from most recent snapshot only
        setRecipients(data.slice(0, 5)); // Show top 5 recipients
      } catch (err) {
        console.error("Failed to fetch recipients:", err);
        setError("Failed to load recipients");
        // Set empty array on error so carousel doesn't break
        setRecipients([]);
      } finally {
        setLoading(false);
      }
    }

    fetchRecipients();

    // Refresh every 30 seconds
    const interval = setInterval(fetchRecipients, 30000);
    return () => clearInterval(interval);
  }, []);

  // Trigger refresh when countdown hits zero
  useEffect(() => {
    if (isCountdownZero) {
      console.log("[TopRecipientsCarousel] Countdown hit zero - refreshing recipients");
      async function fetchRecipients() {
        try {
          setLoading(true);
          setError(null);
          const data = await getRecentSnapshots();
          setRecipients(data.slice(0, 5));
        } catch (err) {
          console.error("Failed to fetch recipients:", err);
          setError("Failed to load recipients");
          setRecipients([]);
        } finally {
          setLoading(false);
        }
      }
      fetchRecipients();
    }
  }, [isCountdownZero]);

  // If loading or error, show placeholder messages
  if (loading && recipients.length === 0) {
    return (
        <div className="flex gap-2 justify-center">
        <div className="shrink-0 rounded-sm border border-white/40 bg-white/95 px-4 py-1.5 text-xs font-mono uppercase tracking-widest text-black shadow-[0_0_30px_rgba(0,0,0,0.4)] whitespace-nowrap">
          Loading recipients...
        </div>
      </div>
    );
  }

  if (error && recipients.length === 0) {
    return (
        <div className="flex gap-2 justify-center">
        <div className="shrink-0 rounded-sm border border-white/40 bg-white/95 px-4 py-1.5 text-xs font-mono uppercase tracking-widest text-black shadow-[0_0_30px_rgba(0,0,0,0.4)] whitespace-nowrap">
          {error}
        </div>
      </div>
    );
  }

  // If no recipients, show placeholder
  if (recipients.length === 0) {
    return (
        <div className="flex gap-2 justify-center">
        <div className="shrink-0 rounded-sm border border-white/40 bg-white/95 px-4 py-1.5 text-xs font-mono uppercase tracking-widest text-black shadow-[0_0_30px_rgba(0,0,0,0.4)] whitespace-nowrap">
          No recipients yet
        </div>
      </div>
    );
  }

  // Function to construct ICP dashboard URL
  const getDashboardUrl = (principal: string): string => {
    return `https://www.icexplorer.io/address/details/${principal}`;
  };

  // For large screens: show static top 5, clickable
  // For smaller screens: show scrolling carousel (repeat 6 times for smooth infinite scroll)
  const carouselItems = [
    ...recipients, 
    ...recipients, 
    ...recipients,
    ...recipients,
    ...recipients,
    ...recipients
  ];

  return (
    <>
      {/* Large screens: Static top 5 */}
      <div className={`hidden lg:flex gap-2 justify-center items-center w-full overflow-visible ${isCountdownZero ? 'animate-vibrate-flash' : ''}`}>
        {recipients.slice(0, 5).map((recipient, idx) => (
          <a
            key={`${recipient.principal}-${idx}`}
            href={getDashboardUrl(recipient.principal)}
            target="_blank"
            rel="noopener noreferrer"
            className={`shrink-0 rounded-sm border border-white/40 bg-white/95 px-4 py-1.5 text-[13px] font-mono uppercase tracking-widest text-black shadow-[0_0_30px_rgba(0,0,0,0.4)] whitespace-nowrap hover:bg-white cursor-pointer transition-colors ${isCountdownZero ? 'animate-vibrate-flash' : ''}`}
            style={isCountdownZero ? { animation: 'carousel-vibrate-flash 0.15s ease-in-out infinite, carousel-color-flash 0.15s ease-in-out infinite' } : {}}
          >
            {formatPrincipal(recipient.principal)} <span className="font-bold">  earned {formatICP(recipient.amount)}</span>
          </a>
        ))}
      </div>

      {/* Smaller screens: Scrolling carousel */}
      <div className="relative w-full overflow-hidden lg:hidden px-2">
        <div 
          className="flex gap-2 animate-scroll"
          style={isCountdownZero ? { 
            animation: 'scroll 30s linear infinite, carousel-vibrate-flash 0.15s ease-in-out infinite'
          } : {}}
        >
          {carouselItems.map((recipient, idx) => (
            <a
              key={`${recipient.principal}-${idx}`}
              href={getDashboardUrl(recipient.principal)}
              target="_blank"
              rel="noopener noreferrer"
              className={`shrink-0 rounded-sm border border-white/40 bg-white/95 px-3 py-1.5 text-xs font-mono uppercase tracking-widest text-black shadow-[0_0_30px_rgba(0,0,0,0.4)] whitespace-nowrap w-[220px] min-w-[220px] max-w-[220px] flex items-center justify-start hover:bg-white cursor-pointer transition-colors`}
              style={isCountdownZero ? { animation: 'carousel-color-flash 0.15s ease-in-out infinite' } : {}}
            >
              {formatPrincipal(recipient.principal)}- <span className="font-bold">  earned {formatICP(recipient.amount)}</span>
            </a>
          ))}
        </div>
      </div>
    </>
  );
}

