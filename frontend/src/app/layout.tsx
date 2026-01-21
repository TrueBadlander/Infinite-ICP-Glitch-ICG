import type { Metadata } from "next";
import { Space_Mono, Black_Ops_One } from "next/font/google";
import "./globals.css";

const mono = Space_Mono({
  subsets: ["latin"],
  weight: ["400", "700"],
  variable: "--font-mono",
  display: "swap",
});

const glitch = Black_Ops_One({
  subsets: ["latin"],
  weight: "400",
  variable: "--font-glitch",
  display: "swap",
});

export const metadata: Metadata = {
  title: "Infinite ICP Glitch",
  description:
    "Foundation for the Infinite ICP Glitch dashboard that visualizes canister activity.",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en">
      <body className={`${mono.variable} ${glitch.variable}`}>
        <div className="app-shell">{children}</div>
      </body>
    </html>
  );
}
