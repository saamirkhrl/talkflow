"use client";

import { Download, X } from "lucide-react";
import { type ReactNode, useEffect, useRef, useState } from "react";
import { useLenis } from "lenis/react";
import { cn } from "@/lib/cn";
import { BUILDS, REPO_URL, type BuildId, WINDOWS_LEGACY } from "./content";
import { InstallCommand } from "./DownloadCta";
import { GlassSky } from "./GlassSky";

type Arch = "arm" | "x86" | null;

const CHOICES: BuildId[] = ["mac-apple-silicon", "mac-intel"];
const ARCH_OF: Partial<Record<BuildId, Arch>> = {
  "mac-apple-silicon": "arm",
  "mac-intel": "x86",
};

// Best guess at this Mac's processor, or null when the browser won't say.
// Chromium reports it directly; elsewhere the WebGL renderer names the chip
// on most Macs ("Apple M2"), but Safari reports only "Apple GPU".
async function detectArch(): Promise<Arch> {
  const nav = navigator as Navigator & {
    userAgentData?: { getHighEntropyValues?: (hints: string[]) => Promise<{ architecture?: string }> };
  };
  try {
    const hints = await nav.userAgentData?.getHighEntropyValues?.(["architecture"]);
    if (hints?.architecture === "arm") return "arm";
    if (hints?.architecture === "x86") return "x86";
  } catch {}
  try {
    const gl = document.createElement("canvas").getContext("webgl");
    const ext = gl?.getExtension("WEBGL_debug_renderer_info");
    const renderer = ext && gl ? String(gl.getParameter(ext.UNMASKED_RENDERER_WEBGL)) : "";
    if (/Apple M\d/.test(renderer)) return "arm";
    if (/Intel|AMD|Radeon|NVIDIA/i.test(renderer)) return "x86";
  } catch {}
  return null;
}

// The Mac download page: Apple Silicon or Intel, with the chips each is for.
// /tester reuses it with its own heading.
export function DownloadChooser({ title = "Download talkflow for Mac" }: { title?: string }) {
  const [arch, setArch] = useState<Arch>(null);
  const steps = useRef<HTMLDialogElement>(null);
  // The site's smooth scrolling (Lenis) takes every wheel event for the page.
  // While the steps are open it is paused, so the page behind stays put, and
  // the dialog opts out of it (data-lenis-prevent) so it scrolls itself.
  const lenis = useLenis();
  useEffect(() => {
    detectArch().then(setArch);
  }, []);

  return (
    // At least a screen tall, so the footer's big wordmark waits below the fold instead of peeking up under the choices.
    <main className="min-h-svh px-3 pt-28 pb-20 sm:px-4 sm:pt-32 sm:pb-28">
      <div className="glass mx-auto max-w-[860px] px-[clamp(24px,6vw,72px)] py-[clamp(40px,6vw,72px)]">
        <GlassSky />
        <h1 className="font-serif text-[clamp(40px,6vw,64px)] leading-[1.02] font-normal tracking-[-0.02em]">
          {title}
        </h1>

        <div className="mt-10 grid gap-4 sm:grid-cols-2">
          {CHOICES.map((id) => {
            const build = BUILDS[id];
            const recommended = arch !== null && ARCH_OF[id] === arch;
            return (
              // A plain link: the route redirects to the release file.
              <a
                key={id}
                href={`/download/${id}`}
                // The link still downloads; the steps open over the page so
                // nobody gets stuck at macOS's "can't be opened" warning.
                onClick={() => {
                  lenis?.stop();
                  steps.current?.showModal();
                }}
                className={cn(
                  "flex flex-col rounded-3xl border p-6 text-left transition-colors hover:bg-ink/[0.03]",
                  recommended ? "border-ink" : "border-line",
                )}
              >
                <span className="flex items-center justify-between gap-3">
                  <span className="font-serif text-[30px] leading-none">{build.label}</span>
                  {recommended && (
                    <span className="whitespace-nowrap rounded-full bg-ink px-2.5 py-1 text-[12px] font-medium text-paper">
                      Recommended
                    </span>
                  )}
                </span>
                <span className="mt-4 flex flex-wrap gap-1.5">
                  {build.chips.map((chip) => (
                    <span key={chip} className="rounded-full border border-line px-2.5 py-0.5 text-[13px] text-graphite">
                      {chip}
                    </span>
                  ))}
                </span>
                <span className="mt-auto inline-flex items-center gap-2 pt-6 text-[15px] font-medium text-ink">
                  <Download size={16} aria-hidden="true" /> Download
                </span>
              </a>
            );
          })}
        </div>

        <AfterDownload />
        <StepsDialog ref={steps} onClose={() => lenis?.start()} />
        <Legacy />
      </div>
    </main>
  );
}

// talkflow is not notarized, so macOS blocks the first open. Since macOS 15
// right-click > Open no longer gets past that; the way through is Open Anyway
// in Privacy & Security, which shows for about an hour after the blocked open.
const STEPS: ReactNode[] = [
  "Open the downloaded file and drag talkflow into Applications.",
  <>
    Open talkflow. macOS will say it can&apos;t be opened. Click <strong className="font-semibold">Done</strong>, not Move
    to Trash.
  </>,
  <>
    Open <strong className="font-semibold">System Settings</strong>, then{" "}
    <strong className="font-semibold">Privacy &amp; Security</strong>, scroll down to Security, and click{" "}
    <strong className="font-semibold">Open Anyway</strong> next to talkflow. Enter your Mac password.
  </>,
  "Open talkflow again. Setup takes it from there.",
];

// Real screenshots of each step, taken on a Mac (macOS 27, dark mode), in
// public/download-steps/. Sizes are the files' pixels, which are 2x, so each
// shows at most at half that width. A step without one shows text only.
type Shot = { src: string; alt: string; width: number; height: number };
const SHOTS: (Shot | null)[] = [
  {
    src: "/download-steps/drag-to-applications.webp",
    alt: "The talkflow disk image window: drag talkflow to the Applications folder.",
    width: 1316,
    height: 852,
  },
  {
    src: "/download-steps/not-opened.webp",
    alt: "macOS warning: \u201ctalkflow\u201d Not Opened, with Move to Trash and Done buttons.",
    width: 519,
    height: 555,
  },
  {
    src: "/download-steps/open-anyway.webp",
    alt: "Privacy & Security, under Security: \u201ctalkflow\u201d was blocked to protect your Mac, with an Open Anyway button.",
    width: 982,
    height: 372,
  },
  null,
];

function StepShot({ shot }: { shot: Shot }) {
  return (
    // eslint-disable-next-line @next/next/no-img-element -- static screenshots, already sized
    <img
      src={shot.src}
      alt={shot.alt}
      width={shot.width}
      height={shot.height}
      loading="lazy"
      style={{ maxWidth: shot.width / 2 }}
      className="mx-auto h-auto w-full drop-shadow-[0_12px_30px_rgb(0_0_0/0.25)]"
    />
  );
}

// Opens when a download starts: why macOS asks, then every step with its
// screenshot. Closes on Escape, the close button or a click outside.
function StepsDialog({ ref, onClose }: { ref: React.Ref<HTMLDialogElement>; onClose: () => void }) {
  return (
    <dialog
      ref={ref}
      data-lenis-prevent
      onClose={onClose}
      aria-labelledby="steps-title"
      onClick={(e) => {
        if (e.target === e.currentTarget) e.currentTarget.close();
      }}
      className="m-auto max-h-[92svh] w-[min(720px,calc(100vw-32px))] overflow-y-auto overscroll-contain rounded-3xl bg-paper p-0 text-ink shadow-[0_24px_80px_rgb(0_0_0/0.35)] backdrop:bg-black/50"
    >
      <div className="relative px-[clamp(20px,5vw,44px)] py-[clamp(24px,5vw,40px)]">
        <form method="dialog" className="absolute right-4 top-4">
          <button aria-label="Close" className="flex size-9 items-center justify-center rounded-full hover:bg-ink/5">
            <X size={18} aria-hidden="true" />
          </button>
        </form>
        <h2 id="steps-title" className="pr-10 font-serif text-[clamp(28px,4vw,36px)] leading-[1.1] font-normal tracking-[-0.01em]">
          Your download is starting
        </h2>
        <p className="mt-3 text-[16px] leading-relaxed text-graphite">
          talkflow is free and open source, and it isn&apos;t distributed through Apple. So the first time you open it,
          macOS blocks it and you allow it once in <strong className="font-semibold text-ink">Privacy &amp; Security</strong>{" "}
          with <strong className="font-semibold text-ink">Open Anyway</strong>. Every line of code is{" "}
          <a href={REPO_URL} target="_blank" rel="noopener noreferrer" className="text-ink underline underline-offset-4">
            on GitHub
          </a>
          .
        </p>
        <ol className="mt-8 flex flex-col gap-8">
          {STEPS.map((step, index) => {
            const shot = SHOTS[index];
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
          <button className="rounded-full bg-ink px-6 py-2.5 text-[15px] font-medium text-paper">Got it</button>
        </form>
      </div>
    </dialog>
  );
}

function AfterDownload() {
  return (
    <section aria-labelledby="after-download" className="mt-14 border-t border-line pt-12">
      <h2 id="after-download" className="font-serif text-[clamp(28px,4vw,38px)] leading-[1.1] font-normal tracking-[-0.01em]">
        After you download
      </h2>
      <p className="mt-3 max-w-[60ch] text-[16px] leading-relaxed text-graphite">
        talkflow is a free, open-source app that isn&apos;t distributed through Apple, so macOS asks you to confirm it once.
        Every line of code is{" "}
        <a href={REPO_URL} target="_blank" rel="noopener noreferrer" className="text-ink underline underline-offset-4">
          on GitHub
        </a>
        .
      </p>

      <div className="mt-8 grid items-center gap-8 md:grid-cols-[1fr_minmax(0,330px)]">
        <ol className="flex flex-col gap-5">
          {STEPS.map((step, index) => (
            <li key={index} className="flex gap-4 text-[16px] leading-relaxed">
              <span
                aria-hidden="true"
                className="flex size-7 flex-none items-center justify-center rounded-full border border-line font-serif text-[15px]"
              >
                {index + 1}
              </span>
              <span className="pt-0.5">{step}</span>
            </li>
          ))}
        </ol>
        {SHOTS[2] && <StepShot shot={SHOTS[2]} />}
      </div>

      <div className="mt-10 flex flex-col gap-3">
        <p className="text-[15px] text-graphite">Or install from Terminal, which skips the warning:</p>
        <div className="min-w-0 max-w-full">
          <InstallCommand />
        </div>
      </div>
    </section>
  );
}

// The Windows app is no longer updated, but its last release still works.
function Legacy() {
  return (
    <section aria-labelledby="legacy" className="mt-14 border-t border-line pt-12">
      <h2 id="legacy" className="font-serif text-[clamp(28px,4vw,38px)] leading-[1.1] font-normal tracking-[-0.01em]">
        Legacy
      </h2>
      <p className="mt-3 max-w-[60ch] text-[16px] leading-relaxed text-graphite">
        talkflow {WINDOWS_LEGACY.version} for Windows still works on Windows 10 (version 1809) and 11, Arm PCs included.
        It isn&apos;t up to date: it no longer gets updates, so it doesn&apos;t have newer features like meeting notes.
      </p>
      <a
        href={WINDOWS_LEGACY.path}
        className="mt-6 inline-flex items-center gap-2 rounded-full border border-line px-5 py-2.5 text-[15px] font-medium text-ink transition-colors hover:bg-ink/[0.03]"
      >
        <Download size={16} aria-hidden="true" /> Download for Windows ({WINDOWS_LEGACY.version})
      </a>
    </section>
  );
}
