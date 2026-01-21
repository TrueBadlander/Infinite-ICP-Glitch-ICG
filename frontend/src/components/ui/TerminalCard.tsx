import type { ReactNode } from "react";

type TerminalCardProps = {
  title?: string;
  subtitle?: string;
  accent?: boolean;
  children: ReactNode;
  footer?: ReactNode;
  className?: string;
};

export function TerminalCard({
  title,
  subtitle,
  accent,
  children,
  footer,
  className,
}: TerminalCardProps) {
  const classes = ["terminal-card", accent ? "terminal-card--accent" : "", className]
    .filter(Boolean)
    .join(" ");

  return (
    <article className={classes}>
      {title ? (
        <header className="terminal-card__title">
          <span>{title}</span>
          {subtitle ? <span className="terminal-card__subtitle">{subtitle}</span> : null}
        </header>
      ) : null}
      <div className="terminal-card__body">{children}</div>
      {footer ? <footer className="terminal-card__footer">{footer}</footer> : null}
    </article>
  );
}

