import { redirect } from "next/navigation";
import { BUILDS, WINDOWS_LEGACY, buildUrl, type BuildId } from "@/components/landing/content";

// Download paths of the legacy Windows app. Its last release (0.1.13) is
// still offered, pinned, under Legacy on the download page.
const WINDOWS = new Set(["windows", "windows-x64", "windows-arm64"]);

// talkflow.live/download/<build> -> the newest release file for that build,
// so the browser downloads it straight away. The Mac files are attached when
// the release is created, so GitHub's latest-release URL is always the newest
// one, worked out by GitHub when the browser asks. No lookup, nothing that can
// go stale. Anything else goes to the Mac page.
export async function GET(_request: Request, { params }: { params: Promise<{ build: string }> }) {
  const { build } = await params;
  if (WINDOWS.has(build)) redirect(WINDOWS_LEGACY.url);
  if (!(build in BUILDS)) redirect("/download/mac");
  redirect(buildUrl(build as BuildId));
}
