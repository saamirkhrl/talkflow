"use client";

import { Check, Copy, X } from "lucide-react";
import { useLenis } from "lenis/react";
import Link from "next/link";
import { useRef, useState } from "react";
import { AppIcon } from "@/components/brand/Logo";
import { cn } from "@/lib/cn";
import { MAC_DOWNLOAD_URL, WINDOWS_AVAILABLE, WINDOWS_DOWNLOAD_PATH } from "@/components/landing/content";
import { SHOTS, StepShot } from "@/components/landing/DownloadChooser";
import { LiquidGlass } from "@/components/landing/LiquidGlass";
import { buttonClass, GLASS_CORAL, RecDot, Waveform } from "@/components/landing/primitives";
import { useVisitor } from "@/components/landing/visitor";
import { WINDOWS_SHOTS, WINDOWS_STEP_LABELS } from "@/components/landing/WindowsDownload";

// Copies text, with a fallback for browsers (in-app browsers such as
// Instagram's) where the Clipboard API is missing or refused.
async function copyText(text: string): Promise<boolean> {
  try {
    await navigator.clipboard.writeText(text);
    return true;
  } catch {
    const area = document.createElement("textarea");
    area.value = text;
    area.setAttribute("readonly", "");
    area.style.position = "fixed";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.select();
    const ok = document.execCommand("copy");
    document.body.removeChild(area);
    return ok;
  }
}

// The page's main action, used at the top and above the prompt box: one
// button that copies the prompt and downloads talkflow in the same click, and
// a small round copy button for people who only want the prompt.
//
// Only one file is downloaded, in this tab: a second download makes Chrome
// ask "download multiple files?". The click then opens a dialog saying the
// prompt is on the clipboard, that talkflow is downloading, and what talkflow
// does. Macs get the newest disk image straight from GitHub releases, and Windows
// PCs the installer through our download route. Phones can't run either, so
// they get a plain "Copy the prompt" button.
export function PromptActions({ prompt, className }: { prompt: string; className?: string }) {
  const { os, mobile } = useVisitor();
  const [copied, setCopied] = useState(false);
  const [withDownload, setWithDownload] = useState(false);
  const dialog = useRef<HTMLDialogElement>(null);
  // The site's smooth scrolling (Lenis) is paused while the dialog is open,
  // so the page behind stays put.
  const lenis = useLenis();

  const copy = async () => {
    const ok = await copyText(prompt);
    setCopied(ok);
    if (ok) setTimeout(() => setCopied(false), 2000);
  };

  const talkflowUrl = os === "mac" ? MAC_DOWNLOAD_URL : os === "windows" && WINDOWS_AVAILABLE ? WINDOWS_DOWNLOAD_PATH : null;

  const copyAndDownload = async () => {
    await copyText(prompt);
    if (talkflowUrl) window.location.href = talkflowUrl;
    setWithDownload(Boolean(talkflowUrl));
    lenis?.stop();
    dialog.current?.showModal();
  };

  const status = (
    <span aria-live="polite" className="sr-only">
      {copied ? "Prompt copied to the clipboard" : ""}
    </span>
  );

  if (mobile) {
    return (
      <div className={cn("flex items-center", className)}>
        <button type="button" onClick={copy} className={cn(buttonClass.primary, "h-12 cursor-pointer px-6 text-[16px]")}>
          <LiquidGlass tint={GLASS_CORAL} />
          {copied ? <Check size={18} aria-hidden="true" /> : <Copy size={18} aria-hidden="true" />}
          {copied ? "Copied" : "Copy the prompt"}
        </button>
        {status}
      </div>
    );
  }

  return (
    <div className={cn("flex flex-wrap items-center gap-3", className)}>
      <button type="button" onClick={copyAndDownload} className={cn(buttonClass.primary, "h-12 cursor-pointer px-6 text-[16px]")}>
        <LiquidGlass tint={GLASS_CORAL} />
        <Copy size={18} aria-hidden="true" />
        {talkflowUrl ? "Copy prompt + download talkflow" : "Copy the prompt"}
      </button>
      <button
        type="button"
        onClick={copy}
        aria-label={copied ? "Copied" : "Copy the prompt"}
        title={copied ? "Copied" : "Copy the prompt"}
        className={cn(buttonClass.secondary, "size-12 cursor-pointer")}
      >
        <LiquidGlass tint="rgb(7 28 102 / 0.32)" />
        {copied ? <Check size={18} aria-hidden="true" /> : <Copy size={18} aria-hidden="true" />}
      </button>
      {status}
      <CopiedDialog ref={dialog} withDownload={withDownload} os={os} onClose={() => lenis?.start()} />
    </div>
  );
}

// How to open talkflow the first time on a Mac, told by the screenshots of
// the Mac download page with a few words each. talkflow isn't notarized, so
// macOS blocks the first open until Open Anyway is clicked.
const MAC_STEPS = [
  "Drag talkflow into Applications",
  "Open it, then click Done",
  "System Settings > Privacy & Security > Open Anyway",
  "Open talkflow again",
];

// On Windows: SmartScreen stops the unsigned installer until Run anyway is clicked.
function OpenSteps({ windows }: { windows: boolean }) {
  const labels = windows ? WINDOWS_STEP_LABELS : MAC_STEPS;
  const shots = windows ? WINDOWS_SHOTS : SHOTS;
  return (
    <ol className="mt-7! flex list-none! flex-col gap-6 pl-0!">
      {labels.map((label, index) => {
        const shot = shots[index];
        return (
          <li key={label} className="mt-0! flex flex-col gap-3 pl-0!">
            <span className="flex items-center gap-3 text-[15px] font-medium">
              <span aria-hidden="true" className="flex size-7 flex-none items-center justify-center rounded-full bg-ink font-serif text-[15px] text-paper">
                {index + 1}
              </span>
              {label}
            </span>
            {shot && <StepShot shot={shot} />}
          </li>
        );
      })}
    </ol>
  );
}

// Links inside the dialog leave the page: close it first, so smooth
// scrolling starts again (onClose) before the next page loads.
function closeDialog(event: React.MouseEvent<HTMLElement>) {
  event.currentTarget.closest("dialog")?.close();
}

// Opens after "Copy prompt + download talkflow": the prompt is on the
// clipboard, talkflow is downloading, and what talkflow does. Closes on
// Escape, the close button or a click outside.
function CopiedDialog({
  ref,
  withDownload,
  os,
  onClose,
}: {
  ref: React.Ref<HTMLDialogElement>;
  withDownload: boolean;
  os: ReturnType<typeof useVisitor>["os"];
  onClose: () => void;
}) {
  return (
    <dialog
      ref={ref}
      data-lenis-prevent
      onClose={onClose}
      aria-labelledby="copied-title"
      onClick={(e) => {
        if (e.target === e.currentTarget) e.currentTarget.close();
      }}
      className="m-auto max-h-[92svh] w-[min(560px,calc(100vw-32px))] overflow-y-auto overscroll-contain rounded-3xl bg-paper p-0 text-left text-ink shadow-[0_24px_80px_rgb(0_0_0/0.35)] backdrop:bg-black/50"
    >
      <div className="relative p-8">
        <form method="dialog" className="absolute right-5 top-5">
          <button aria-label="Close" className="flex size-9 cursor-pointer items-center justify-center rounded-full hover:bg-ink/5">
            <X size={18} aria-hidden="true" />
          </button>
        </form>

        <h2 id="copied-title" className="mt-0! pr-10 font-serif text-[clamp(32px,5vw,40px)]! leading-[1.1]! font-normal! tracking-[-0.02em]!">
          Your prompt is copied
        </h2>

        {withDownload && (
          <div className="mt-7">
            <div className="flex items-center gap-3">
              <AppIcon className="size-11 flex-none" />
              <div>
                <p className="mt-0! text-[16px] font-semibold">talkflow is downloading too</p>
                <p className="mt-0.5! text-[14px] text-graphite">Free and open source. It runs on your own computer.</p>
              </div>
            </div>

            <p className="mt-4! text-[15px] leading-relaxed">
              You&apos;re about to describe a lot of ideas to Claude. With talkflow you hold a key, say it and let go. Your
              words are typed into Claude Code, or any other app you&apos;re in.
            </p>

            {/* What it looks like: talking an idea into Claude Code. */}
            <div aria-hidden="true" className="mt-4 flex flex-col gap-2 rounded-xl bg-[#1e1e1e] p-4 font-mono text-[13px] text-[#e8e6e3]">
              <span className="flex items-center gap-2 text-[#999999]">
                <RecDot />
                <Waveform bars={10} height={14} barWidth={2} gap={2} className="text-[#d77757]" />
                holding fn
              </span>
              <span>
                <span className="text-[#999999]">&gt; </span>make a video where in this town every lie makes you one inch
                shorter
              </span>
            </div>

            {(os === "mac" || os === "windows") && <OpenSteps windows={os === "windows"} />}
          </div>
        )}

        <div className="mt-7 flex flex-wrap items-center gap-3">
          <form method="dialog">
            <button className="cursor-pointer rounded-full bg-ink px-6 py-2.5 text-[15px] font-medium text-paper">Got it</button>
          </form>
          <Link
            href="/"
            onClick={closeDialog}
            className="rounded-full border border-line px-6 py-2.5 text-[15px] font-medium text-ink no-underline! hover:bg-ink/5"
          >
            Check out talkflow
          </Link>
        </div>
      </div>
    </dialog>
  );
}

// The prompt in a scrolling box, with the actions above it.
export function PromptBox({ prompt }: { prompt: string }) {
  return (
    <div className="mt-6">
      <PromptActions prompt={prompt} />
      {/* Lenis drives the page scroll and would swallow the wheel here;
          data-lenis-prevent lets the box scroll itself. */}
      <pre
        data-lenis-prevent
        className="mt-5 max-h-[560px] overflow-auto overscroll-contain rounded-2xl border border-line bg-[rgb(4_16_70/0.55)] p-5 font-mono text-[13px] leading-[1.6] whitespace-pre-wrap text-white/90 [overflow-wrap:anywhere]"
      >
        {prompt}
      </pre>
    </div>
  );
}
