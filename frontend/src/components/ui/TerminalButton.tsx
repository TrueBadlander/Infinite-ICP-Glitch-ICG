import Link from "next/link";
import type { ComponentProps, ReactNode } from "react";

type TerminalButtonBaseProps = {
  label: string;
  sublabel?: string;
  accent?: boolean;
  icon?: ReactNode;
  className?: string;
};

type TerminalButtonProps = TerminalButtonBaseProps &
  (
    | {
        href: string;
        onClick?: never;
      }
    | {
        href?: never;
        onClick?: ComponentProps<"button">["onClick"];
      }
  );

const cx = (...classes: Array<string | undefined | false>) =>
  classes.filter(Boolean).join(" ");

export function TerminalButton({
  label,
  sublabel,
  accent,
  icon,
  className,
  ...rest
}: TerminalButtonProps) {
  const content = (
    <>
      <span className="btn__icon">{icon ?? "›_"}</span>
      <span className="btn__label">{label}</span>
      {sublabel ? <span className="btn__sublabel">{sublabel}</span> : null}
    </>
  );

  const classes = cx("btn", accent && "btn--accent", className);

  if ("href" in rest && rest.href) {
    return (
      <Link className={classes} href={rest.href}>
        {content}
      </Link>
    );
  }

  return (
    <button type="button" className={classes} onClick={rest.onClick}>
      {content}
    </button>
  );
}

