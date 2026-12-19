"use client";

import { Star } from "lucide-react";
import Link from "next/link";
import { useSyncExternalStore } from "react";
import { Wordmark } from "@/components/brand/Logo";
import { cn } from "@/lib/cn";
import { BrandLogo } from "./BrandLogo";
import { OS_LOGOS } from "./brand-logos.generated";
import { REPO_URL, SHOW_OS_LOGOS, WINDOWS_AVAILABLE, WINDOWS_DOWNLOAD_PATH } from "./content";
import { openWindowsSteps } from "./WindowsDownload";
import { GithubIcon } from "./GithubIcon";
import { LiquidGlass } from "./LiquidGlass";
import { buttonClass, GLASS_CLEAR, GLASS_CORAL } from "./primitives";
import { useVisitor } from "./visitor";

function subscribeScroll(onChange: () => void) {
  addEventListener("scroll", onChange, { passive: true });
  return () => removeEventListener("scroll", onChange);
}

const LINKS = [
  ["Features", "/#features"],
  ["Privacy", "/privacy"],
  ["FAQs", "/#faq"],
];

// A floating pill that tightens and turns deep blue once the page moves.
export function Nav({ stars }: { stars: number | null }) {
  const { os, mobile } = useVisitor();
  const scrolled = useSyncExternalStore(subscribeScroll, () => scrollY > 24, () => false);

  return (
    <header className="pointer-events-none fixed inset-x-0 top-3 z-50 flex justify-center px-3 sm:top-4">
      <nav
        aria-label="Main"
        className={cn(
          "pointer-events-auto relative z-0 flex w-full items-center gap-1 rounded-full border pr-3 pl-3 text-white [text-shadow:0_1px_10px_rgb(8_36_140/0.55)] transition-[max-width,height,background-color,box-shadow,border-color] duration-500 ease-[cubic-bezier(.2,.8,.2,1)] sm:pl-4",
          scrolled
            ? "h-12 max-w-[700px] border-white/15 shadow-[0_16px_40px_-18px_rgba(3,12,60,0.8)] before:absolute before:inset-0 before:-z-10 before:rounded-full before:bg-[#0a2a8c]/90"
            : "h-14 max-w-[1120px] border-transparent bg-transparent",
        )}
      >
        <Link href="/#top" aria-label="talkflow home" className="mr-auto inline-flex items-center rounded-full">
          <Wordmark className={cn("transition-[font-size] duration-500", scrolled ? "text-[19px]" : "text-[21px]")} />
        </Link>

        {!mobile && (
          <div className="flex items-center text-[15px] text-white/85">
            {LINKS.map(([label, href]) => (
              <a key={href} href={href} className="rounded-full px-3 py-1.5 transition-colors hover:bg-white/10 hover:text-white">
                {label}
              </a>
            ))}
          </div>
        )}

        <a
          // Macs go to the Apple Silicon / Intel page and Windows PCs download
          // the installer (or, before it is out, the download section says
          // so). Phones go to the download section.
          href={mobile ? "/#download" : os === "mac" ? "/download/mac" : WINDOWS_AVAILABLE ? WINDOWS_DOWNLOAD_PATH : "/#download"}
          // The Windows installer downloads and the steps past SmartScreen open over the page.
          onClick={!mobile && os !== "mac" && WINDOWS_AVAILABLE ? openWindowsSteps : undefined}
          className={cn(buttonClass.secondary, "mr-1 px-4 text-[15px] transition-[height] duration-500", scrolled ? "h-9" : "h-10")}
        >
          {SHOW_OS_LOGOS && !mobile && (
            <BrandLogo logo={os === "windows" ? OS_LOGOS.windows : OS_LOGOS.apple} className="size-[15px] -translate-y-px" />
          )}
          <LiquidGlass tint={GLASS_CLEAR} />
          Download
        </a>

        <a
          href={REPO_URL}
          target="_blank" rel="noopener noreferrer"
          aria-label={stars === null ? "talkflow on GitHub" : `Star talkflow on GitHub (${stars} stars)`}
          className={cn(buttonClass.primary, "px-4 text-[15px] transition-[height] duration-500", scrolled ? "h-9" : "h-10")}
        >
          <LiquidGlass tint={GLASS_CORAL} />
          <GithubIcon size={17} />
          {!mobile && <span>GitHub</span>}
          {!mobile && stars !== null && (
            <span className="flex items-center gap-1 border-l border-paper/25 pl-2 tabular-nums">
              <Star size={14} strokeWidth={1.75} className="fill-current" aria-hidden="true" />
              {stars.toLocaleString("en-US")}
            </span>
          )}
        </a>
      </nav>
    </header>
  );
}
