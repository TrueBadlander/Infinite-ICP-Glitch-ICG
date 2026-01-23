import type { Metadata } from "next";
import {
  Geist,
  Geist_Mono,
  Rubik_Glitch,
  Rubik_Mono_One,
  VT323,
} from "next/font/google";
import localFont from "next/font/local";
import "./globals.css";

const geistSans = Geist({
  variable: "--font-geist-sans",
  subsets: ["latin"],
});

const geistMono = Geist_Mono({
  variable: "--font-geist-mono",
  subsets: ["latin"],
  weight: ["100", "200", "300", "400", "500", "600", "700"],
});

const rubikGlitch = Rubik_Glitch({
  weight: "400",
  subsets: ["latin"],
  variable: "--font-glitch",
});

const rubikMono = Rubik_Mono_One({
  weight: "400",
  subsets: ["latin"],
  variable: "--font-mono-display",
});

const vt323 = VT323({
  weight: "400",
  subsets: ["latin"],
  variable: "--font-vt323",
});

// Custom font for counter numbers
const counterFont = localFont({
  src: "./fonts/BadSignal.otf",
  variable: "--font-counter",
  display: "swap",
});

export const metadata: Metadata = {
  title: "Infinite ICP Glitch",
  description: "Earn ICP every 5 minutes directly to your wallet just by holding $ICG",
  icons: {
    icon: '/INFINITE-ICP-GLITCH.png',
  },
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en">
      <head>
        <link rel="icon" href="/favicon.ico" type="image/x-icon" />
        <link rel="icon" href="/INFINITE-ICP-GLITCH.png" type="image/png" />
      </head>
      <body
        className={`${geistSans.variable} ${geistMono.variable} ${rubikGlitch.variable} ${rubikMono.variable} ${vt323.variable} ${counterFont.variable} antialiased`}
      >
        {children}
      </body>
    </html>
  );
}
