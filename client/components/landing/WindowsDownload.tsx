"use client";

import { X } from "lucide-react";
import { type ReactNode, useEffect, useRef } from "react";
import { useLenis } from "lenis/react";
import { REPO_URL, WINDOWS_DOWNLOAD_PATH } from "./content";
import { type Shot, StepShot } from "./DownloadChooser";

// The installer isn't code-signed, so the first time it is opened Windows
// SmartScreen stops it with "Windows protected your PC". More info shows the
// Run anyway button. The installer needs no admin rights, so nothing else asks.
export const WINDOWS_STEPS: ReactNode[] = [
  "Open the downloaded installer, talkflow-windows-x64-setup.exe. If your browser asks whether to keep it, choose Keep.",
  <>
    Windows says it protected your PC. Click <strong className="font-semibold">More info</strong>.
  </>,
  <>
    Click <strong className="font-semibold">Run anyway</strong>. talkflow installs and opens, and setup takes it from there.
  </>,
];

// Short labels for the same steps, for the /prompt page's dialog.
export const WINDOWS_STEP_LABELS = ["Open the installer", "Click More info", "Click Run anyway"];

// Real screenshots, taken on Windows 11 at 150% scaling (so scale 1.5).
export const WINDOWS_SHOTS: (Shot | null)[] = [
  null,
  {
    src: "/download-steps/win-protected.webp",
    alt: "Windows warning: Windows protected your PC. Microsoft Defender SmartScreen prevented an unrecognized app from starting, with a More info link and a Don\u2019t run button.",
    width: 665,
    height: 622,
    scale: 1.5,
  },
  {
    src: "/download-steps/win-run-anyway.webp",
    alt: "The same warning after More info: App talkflow-windows-x64-setup.exe, Publisher Unknown publisher, with Run anyway and Don\u2019t run buttons.",
    width: 665,
    height: 622,
    scale: 1.5,
  },
];

const OPEN_EVENT = "talkflow:windows-steps";

/** Opens the Windows steps dialog (mounted once, in the root layout). */
export function openWindowsSteps() {
  window.dispatchEvent(new Event(OPEN_EVENT));
}

// Every Windows Download button: a plain link (the route redirects to the
// installer, which downloads) that also opens the steps over the page, so
// nobody gets stuck at the SmartScreen warning.
export function WindowsDownloadLink({
  onClick,
  children,
  ...props
}: React.AnchorHTMLAttributes<HTMLAnchorElement> & { children: ReactNode }) {
  return (
    <a
      {...props}
      href={WINDOWS_DOWNLOAD_PATH}
      onClick={(event) => {
        onClick?.(event);
        openWindowsSteps();
      }}
    >
      {children}
    </a>
  );
}

// The dialog: why Windows warns, then every step with its screenshot.
// Closes on Escape, the close button or a click outside.
export function WindowsSteps() {
  const dialog = useRef<HTMLDialogElement>(null);
  // Smooth scrolling (Lenis) is paused while it is open, so the page behind stays put.
  const lenis = useLenis();

  useEffect(() => {
    const open = () => {
      lenis?.stop();
      if (!dialog.current?.open) dialog.current?.showModal();
    };
    window.addEventListener(OPEN_EVENT, open);
    return () => window.removeEventListener(OPEN_EVENT, open);
  }, [lenis]);

  return (
    <dialog
      ref={dialog}
      data-lenis-prevent
      onClose={() => lenis?.start()}
      aria-labelledby="windows-steps-title"
      onClick={(e) => {
        if (e.target === e.currentTarget) e.currentTarget.close();
      }}
      className="m-auto max-h-[92svh] w-[min(720px,calc(100vw-32px))] overflow-y-auto overscroll-contain rounded-3xl bg-paper p-0 text-left text-ink shadow-[0_24px_80px_rgb(0_0_0/0.35)] backdrop:bg-black/50"
    >
      <div className="relative px-[clamp(20px,5vw,44px)] py-[clamp(24px,5vw,40px)]">
        <form method="dialog" className="absolute right-4 top-4">
          <button aria-label="Close" className="flex size-9 cursor-pointer items-center justify-center rounded-full hover:bg-ink/5">
            <X size={18} aria-hidden="true" />
          </button>
        </form>
        <h2
          id="windows-steps-title"
          className="pr-10 font-serif text-[clamp(28px,4vw,36px)] leading-[1.1] font-normal tracking-[-0.01em]"
        >
          Your download is starting
        </h2>
        <p className="mt-3 text-[16px] leading-relaxed text-graphite">
          talkflow is free and open source, and its installer isn&apos;t signed with a paid certificate. So the first time you
          open it, Windows stops it and you allow it once with <strong className="font-semibold text-ink">More info</strong>{" "}
          and <strong className="font-semibold text-ink">Run anyway</strong>. Every line of code is{" "}
          <a href={REPO_URL} target="_blank" rel="noopener noreferrer" className="text-ink underline underline-offset-4">
            on GitHub
          </a>
          .
        </p>
        <ol className="mt-8 flex flex-col gap-8">
          {WINDOWS_STEPS.map((step, index) => {
            const shot = WINDOWS_SHOTS[index];
            return (
              <li key={index} className="flex flex-col gap-4">
                <div className="flex gap-4 text-[16px] leading-relaxed">
                  <span
                    aria-hidden="true"
                    className="flex size-7 flex-none items-center justify-center rounded-full border border-line font-serif text-[15px]"
                  >
                    {index + 1}
                  </span>
                  <span className="pt-0.5">{step}</span>
                </div>
                {shot && <StepShot shot={shot} />}
              </li>
            );
          })}
        </ol>
        <form method="dialog" className="mt-8">
          <button className="cursor-pointer rounded-full bg-ink px-6 py-2.5 text-[15px] font-medium text-paper">Got it</button>
        </form>
      </div>
    </dialog>
  );
}
