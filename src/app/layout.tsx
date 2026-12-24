import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";
import { LocationSelector } from "@/components/location-selector";
import { LocationLink } from "@/components/location-link";
import { getLocations } from "@/lib/supabase/public-data";
import "./globals.css";

export const metadata: Metadata = {
  title: "LavaIran | Your community, connected",
  description: "Discover Iranian businesses, services, and events across the United States.",
};

function LogoContents() {
  return (
    <>
      <svg className="brand-map" viewBox="0 0 193 147" aria-hidden="true">
        <defs>
          <linearGradient id="iran-colors" x1="0" x2="0" y1="0" y2="1">
            <stop offset="0" stopColor="#23945b" /><stop offset=".33" stopColor="#23945b" />
            <stop offset=".33" stopColor="#fff" /><stop offset=".66" stopColor="#fff" />
            <stop offset=".66" stopColor="#dc4f4f" /><stop offset="1" stopColor="#dc4f4f" />
          </linearGradient>
        </defs>
        <path fill="url(#iran-colors)" stroke="#fff" strokeWidth="2" d="M44.6 97.9 39.1 92.6 39 87.3 35.8 87.3 37.4 80 32.3 72.4 20 67 13.1 57.5 15.4 49.6 20.4 46.2 19.7 40.4 13.1 37.4 6.6 25.4 1.2 17.4 3.1 14.3 0 2.8 6.8 0 8.4 3.8 13.5 8.4 20.3 9.7 24 9.4 35.8 2 39.5 1.3 42.5 4.2 39 9.2 45.3 14.4 47.7 13.9 50.9 21.3 60.4 23.4 67.3 28.4 81.5 30.1 97.2 27.5 98.1 25.1 106.9 23.2 114 17.5 120.7 17.8 125.1 15.9 132.2 16.8 143.3 21.9 151.3 23 162.7 31.9 170.1 32.2 171 40.6 166.9 53.1 164.2 60.4 168.5 61.8 164.3 67.3 167.5 75.3 168.3 81.6 175.9 83.3 176.7 89.8 167.7 98.8 172.6 104.1 176.6 110.1 186.2 114.5 186.5 123.3 191.2 125 192.1 129.6 177.6 134.7 173.9 146.3 155.1 143.3 144.2 141 132.9 139.7 128.6 127.5 123.8 125.7 116.1 127.5 106.1 132.3 93.8 129 83.7 121.3 74.1 118.5 67.4 109 60.1 95.7 54.7 97.3 48.3 94Z" />
      </svg>
      <span className="brand-name">LavaIran</span>
    </>
  );
}

function Logo() {
  return (
    <Suspense fallback={<Link href="/" className="brand" aria-label="LavaIran home"><LogoContents /></Link>}>
      <LocationLink href="/" className="brand" aria-label="LavaIran home"><LogoContents /></LocationLink>
    </Suspense>
  );
}

async function Locations() {
  const locations = await getLocations();
  return <LocationSelector locations={locations} />;
}

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" data-scroll-behavior="smooth">
      <body>
        <header className="site-header">
          <div className="header-inner">
            <Logo />
            <Suspense fallback={<div className="location-loading">Loading locations…</div>}>
              <Locations />
            </Suspense>
            <nav aria-label="Main navigation">
              <Suspense fallback={<Link href="/">Home</Link>}>
                <LocationLink href="/">Home</LocationLink>
              </Suspense>
              <Suspense fallback={<Link href="/directory">Business Directory</Link>}>
                <LocationLink href="/directory">Business Directory</LocationLink>
              </Suspense>
              <Suspense fallback={<Link href="/events">Events</Link>}>
                <LocationLink href="/events">Events</LocationLink>
              </Suspense>
              <Link href="/#advertise" className="nav-cta">Advertise With Us <span aria-hidden="true">↗</span></Link>
            </nav>
          </div>
        </header>
        <div className="public-body-scroll" role="region" aria-label="Page content" tabIndex={0}>
          {children}
          <footer className="site-footer" id="advertise">
            <div className="footer-inner">
              <nav aria-label="Footer navigation">
                <Link href="/about">About Us</Link>
                <Link href="/contact">Contact Us</Link>
                <Link href="/advertise">Advertise With Us</Link>
                <Link href="/privacy">Privacy Policy</Link>
                <Link href="/terms">Terms of Service</Link>
              </nav>
            </div>
            <div className="footer-bottom">
              <span>© LavaIran. All rights reserved.</span>
              <span>
                Persepolis photo: <a href="https://commons.wikimedia.org/wiki/File:Persepolis_panorama_of_palace_of_100_columns,_with_apadana_stairs_in_the_background.jpg">Bernd81</a>, resized and cropped,{" "}
                <a href="https://creativecommons.org/licenses/by-sa/4.0/">CC BY-SA 4.0</a>. Map outline:{" "}
                <a href="https://www.naturalearthdata.com/about/terms-of-use/">Natural Earth</a>.
              </span>
            </div>
          </footer>
        </div>
      </body>
    </html>
  );
}
