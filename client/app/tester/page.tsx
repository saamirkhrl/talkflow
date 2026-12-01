import type { Metadata } from "next";
import { DownloadChooser } from "@/components/landing/DownloadChooser";
import { pageMetadata } from "@/lib/seo";

// A link to hand to testers: the newest Mac build, with the same install
// steps as /download/mac. Kept out of search results and the sitemap.
export const metadata: Metadata = {
  ...pageMetadata({
    title: "Tester build",
    description: "Download the newest talkflow build for Mac to test it.",
    path: "/tester",
  }),
  robots: { index: false, follow: false },
};

export default function TesterPage() {
  return <DownloadChooser title="Test the new talkflow" />;
}
