export function HeritageBanner({ compact = false }: { compact?: boolean }) {
  return (
    <section className={compact ? "hero home-hero" : "hero"} aria-label="Welcome to LavaIran">
      <div className="hero-inner">
        <h1>Welcome to LavaIran</h1>
        <p>Connecting Iranian communities across the United States.</p>
      </div>
    </section>
  );
}
