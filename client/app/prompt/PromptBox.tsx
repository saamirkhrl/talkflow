"use client";

import { Check, Copy, Download } from "lucide-react";
import { useState } from "react";
import { cn } from "@/lib/cn";
import { MAC_DOWNLOAD_URL, WINDOWS_LEGACY } from "@/components/landing/content";
import { LiquidGlass } from "@/components/landing/LiquidGlass";
import { buttonClass, GLASS_CORAL } from "@/components/landing/primitives";
import { useVisitor } from "@/components/landing/visitor";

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

// Saves the prompt as a Markdown file.
function downloadPrompt(prompt: string) {
  const url = URL.createObjectURL(new Blob([prompt], { type: "text/markdown;charset=utf-8" }));
  const link = document.createElement("a");
  link.href = url;
  link.download = "roblox-story-prompt.md";
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

// The page's main action, used at the top and above the prompt box:
// one button that downloads the prompt and talkflow together, and a small
// round copy button for people who only want the prompt.
//
// Macs get the newest disk image and Windows PCs the legacy installer, both
// straight from GitHub releases, from a new tab (see download below). Any other
// desktop has no talkflow build, so the button downloads only the prompt.
// Phones can't run either, so they get a plain "Copy the prompt" button to
// paste the prompt somewhere they can reach from their computer.
export function PromptActions({ prompt, className }: { prompt: string; className?: string }) {
  const { os, mobile } = useVisitor();
  const [copied, setCopied] = useState(false);

  const copy = async () => {
    const ok = await copyText(prompt);
    setCopied(ok);
    if (ok) setTimeout(() => setCopied(false), 2000);
  };

  const talkflowUrl = os === "mac" ? MAC_DOWNLOAD_URL : os === "windows" ? WINDOWS_LEGACY.url : null;

  // Chrome asks "download multiple files?" when one tab starts a second
  // download, so talkflow is fetched from a new tab: each tab downloads one
  // file, and Chrome closes a tab that only produced a download.
  const download = () => {
    downloadPrompt(prompt);
    if (!talkflowUrl) return;
    const link = document.createElement("a");
    link.href = talkflowUrl;
    link.target = "_blank";
    link.rel = "noopener";
    link.click();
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
      <button type="button" onClick={download} className={cn(buttonClass.primary, "h-12 cursor-pointer px-6 text-[16px]")}>
        <LiquidGlass tint={GLASS_CORAL} />
        <Download size={18} aria-hidden="true" />
        {talkflowUrl ? "Download prompt + talkflow" : "Download prompt"}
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
    </div>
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
