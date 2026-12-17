import { createHash } from "node:crypto";
import { access, readFile } from "node:fs/promises";
import { resolve } from "node:path";

const root = resolve(import.meta.dirname, "..");
const canonicalURL = "https://monknot.app/";
const releasesURL = "https://github.com/RojhatToptamus/monknot/releases";
const expectedAssets = new Map([
  ["icons/apple-touch-icon.png", "1e95f8ecd2186e67e1c33dd37dee8ad8ebab2f480c8091c775bfa9f9b89bc55e"],
  ["icons/brand-icon.png", "8a63a843862321a96613f0a619ae2687153e968daa467af432e6b0d47f69336d"],
  ["icons/favicon-64.png", "8a63a843862321a96613f0a619ae2687153e968daa467af432e6b0d47f69336d"],
  ["social/monknot-social.jpg", "306f476c63a766d67ce7ff358e25ba054258c9fd040177e19b30a0ed26501556"],
  ["shots/icon-graphite.png", "caeea8d148e460babb768f9b99597cee91294b703c7e0c7bcdd567ac4b7c334a"],
  ["shots/macbook-pro.png", "42ab04218d7e3312a25dcc977fcdaa0787a91597c54337490ad5029b0aa8c129"],
  ["shots/editor-dark.jpg", "a4cc1d160e6c3234a0980c9c9a90142539e55f9c605e5d130035b408951d92da"],
  ["shots/split-dark.jpg", "9ed990c0823c865f4cf13f59ef0962318d907964643d197dbfa02cf0c5c8862b"],
  ["shots/pdf-dark.jpg", "da39bbcbf2c023a653b530de2df0cd8f8cf6f55c04324689eab9cf62e7bacb5a"],
  ["shots/terminal-dark.jpg", "a322b2e691661fa04e3edb36e92b58b57c91139f9ebf87a652e502e2a2db19ba"],
  ["shots/editor-light.jpg", "6daa94d360d048c7b7df22a05ff28570b5b09f5c74692f7a581299440c966e13"],
  ["shots/split-light.jpg", "883094d199323b1c8686740c52670f1a8085e565486afa276d0c69fa3cbd6f64"],
  ["shots/pdf-light.jpg", "946f189e84489b7cd26d9fbae538477d3fa121e8c6e60c2b07be88f8302e6556"],
  ["shots/terminal-light.jpg", "184f92a4f4cb7e1a18fa4b793619d1376c21cd9ff97d328de44024f3fb09c2d9"],
  ["shots/writing-assistance.gif", "046505bacd98c0ab8220cdfd576202beb65b1c94a7f0f059672aaea6b9d82557"],
  ["shots/writing-assistance-poster.png", "aa8ab8237f726be3d758eb5d799f31fe01428201473b0e040a8d322ff48d6396"],
  ["shots/writing-assistance-light.gif", "7ff8185d5d9b40d876aeb215b380d20a263d8b8b508709714b3a3914435cba26"],
  ["shots/writing-assistance-light-poster.png", "8d5518dc96ef5b6a3cfbd3bd872d6c141cc6174638611749cc60c7f91a40c446"],
]);

await Promise.all(["index.html", "support.html", "privacy.html", "styles.css", "glyphs.css", "main.js", "page.js", "theme-catalog.json", "robots.txt", "sitemap.xml", "vercel.json", ...expectedAssets.keys()].map((file) => access(resolve(root, file))));

for (const [file, expectedHash] of expectedAssets) {
  const data = await readFile(resolve(root, file));
  const actualHash = createHash("sha256").update(data).digest("hex");
  if (actualHash !== expectedHash) throw new Error(`Supplied asset changed: ${file}`);
}

const html = await readFile(resolve(root, "index.html"), "utf8");
const supportHTML = await readFile(resolve(root, "support.html"), "utf8");
const privacyHTML = await readFile(resolve(root, "privacy.html"), "utf8");
const styles = await readFile(resolve(root, "styles.css"), "utf8");
const script = await readFile(resolve(root, "main.js"), "utf8");
const pageScript = await readFile(resolve(root, "page.js"), "utf8");
const themeCatalog = JSON.parse(await readFile(resolve(root, "theme-catalog.json"), "utf8"));
const robots = await readFile(resolve(root, "robots.txt"), "utf8");
const sitemap = await readFile(resolve(root, "sitemap.xml"), "utf8");
const vercel = JSON.parse(await readFile(resolve(root, "vercel.json"), "utf8"));

if (vercel.buildCommand !== "npm run build" || vercel.outputDirectory !== "dist") {
  throw new Error("Website-level Vercel configuration must build and serve this directory.");
}
if (vercel.cleanUrls !== true || vercel.trailingSlash !== false) {
  throw new Error("Vercel must expose support.html and privacy.html as /support and /privacy.");
}
const expectedAppcastRedirect = {
  source: "/updates/appcast.xml",
  destination: "https://github.com/RojhatToptamus/monknot/releases/latest/download/appcast.xml",
  permanent: false,
};
if (vercel.redirects?.length !== 1 || Object.entries(expectedAppcastRedirect).some(([key, value]) => vercel.redirects[0][key] !== value)) {
  throw new Error("Vercel must redirect the stable Sparkle feed to the latest GitHub Release appcast.");
}

const requiredMarkup = [
  "Edit Markdown, annotate PDFs, and run terminal sessions.",
  "19 light presets. 30 dark.",
  "<title>Monknot: Markdown Editor, PDF Tools, and Terminal</title>",
  'name="application-name" content="Monknot"',
  'name="description"',
  'content="Edit local Markdown and text files, preview and export Markdown, annotate PDFs, and run terminal sessions with optional on-device writing assistance."',
  'property="og:title" content="Monknot: Markdown Editor, PDF Tools, and Terminal"',
  'property="og:description" content="Edit local Markdown and text files, preview and export Markdown, annotate PDFs, and run terminal sessions with optional on-device writing assistance."',
  'name="robots" content="index, follow, max-image-preview:large"',
  `rel="canonical" href="${canonicalURL}"`,
  'property="og:type" content="website"',
  'property="og:site_name" content="Monknot"',
  'property="og:locale" content="en_US"',
  `property="og:url" content="${canonicalURL}"`,
  'property="og:image" content="https://monknot.app/social/monknot-social.jpg"',
  'property="og:image:type" content="image/jpeg"',
  'property="og:image:width" content="1200"',
  'property="og:image:height" content="630"',
  'property="og:image:alt" content="Monknot in split view in dark mode, Markdown source beside the rendered preview."',
  'name="twitter:card" content="summary_large_image"',
  'name="twitter:title" content="Monknot: Markdown Editor, PDF Tools, and Terminal"',
  'name="twitter:description" content="Edit local Markdown and text files, preview and export Markdown, annotate PDFs, and run terminal sessions with optional on-device writing assistance."',
  'name="twitter:image" content="https://monknot.app/social/monknot-social.jpg"',
  'name="twitter:image:alt" content="Monknot in split view in dark mode, Markdown source beside the rendered preview."',
  'rel="icon" type="image/png" sizes="64x64" href="icons/favicon-64.png"',
  'rel="apple-touch-icon" sizes="180x180" href="icons/apple-touch-icon.png"',
  'class="laptop-stage"',
  'class="laptop-screen"',
  'src="shots/macbook-pro.png"',
  'id="theme-list"',
  'id="theme-preview-window"',
  ...["editor", "split", "pdf", "terminal"].flatMap((view) => [
    `data-view="${view}" data-mode="dark"`,
    `data-view="${view}" data-mode="light"`,
    `id="tab-${view}"`,
  ]),
  'data-view="writing" data-mode="dark"',
  'data-view="writing" data-mode="light"',
  'data-static-src="shots/writing-assistance-poster.png"',
  'data-animated-src="shots/writing-assistance.gif"',
  'data-static-src="shots/writing-assistance-light-poster.png"',
  'data-animated-src="shots/writing-assistance-light.gif"',
  'id="tab-writing"',
  'class="writing-demo-toggle"',
];

for (const marker of requiredMarkup) {
  if (!html.includes(marker)) throw new Error(`Missing supplied design element: ${marker}`);
}

if ((html.match(/rel="canonical"/g) ?? []).length !== 1) throw new Error("Expected one canonical URL.");
if (/name=["']keywords["']/i.test(html)) throw new Error("Do not add obsolete keyword metadata.");

const structuredDataMatch = html.match(/<script type="application\/ld\+json">\s*([\s\S]*?)\s*<\/script>/);
if (!structuredDataMatch) throw new Error("Missing WebSite structured data.");
const structuredData = JSON.parse(structuredDataMatch[1]);
if (structuredData["@context"] !== "https://schema.org" || structuredData["@type"] !== "WebSite" || structuredData.name !== "Monknot" || structuredData.url !== canonicalURL) {
  throw new Error("WebSite structured data must match the canonical Monknot identity.");
}
if ("aggregateRating" in structuredData || "review" in structuredData) throw new Error("Do not publish unverified ratings or reviews.");

if (robots.trim() !== `User-agent: *\nAllow: /\n\nSitemap: ${canonicalURL}sitemap.xml`) {
  throw new Error("robots.txt must allow crawling and reference the canonical sitemap.");
}
const sitemapLocations = Array.from(sitemap.matchAll(/<loc>([^<]+)<\/loc>/g), (match) => match[1]);
const expectedSitemapLocations = [canonicalURL, `${canonicalURL}support`, `${canonicalURL}privacy`];
if (sitemapLocations.length !== expectedSitemapLocations.length || expectedSitemapLocations.some((location) => !sitemapLocations.includes(location))) {
  throw new Error("sitemap.xml must contain the canonical homepage, support, and privacy URLs.");
}

for (const marker of [
  'href="/support">Support</a>',
  'href="/privacy">Privacy</a>',
  '© 2026 <a href="https://rojhat.com">Rojhat Toptamuş</a>',
]) {
  if (!html.includes(marker)) throw new Error(`Missing homepage footer element: ${marker}`);
}

for (const marker of [
  'class="download-meta"',
  'class="download-version" hidden',
  'class="download-started" hidden',
  'class="closing-download"',
  'class="closing-version"',
  '<a href="https://github.com/RojhatToptamus/monknot/releases">Releases</a>',
]) {
  if (!html.includes(marker)) throw new Error(`Missing direct-download element: ${marker}`);
}

if ((html.match(/class="primary-download"/g) ?? []).length !== 2) throw new Error("Expected a download button in the hero and at the end of the page.");

const downloadControls = Array.from(html.matchAll(/<a\b[^>]*class="(?:header-download|primary-download)"[^>]*>/g), (match) => match[0]);
if (downloadControls.length !== 3 || downloadControls.some((control) => !control.includes(`href="${releasesURL}"`))) {
  throw new Error("Each download control must ship pointing at the releases page until the latest build resolves.");
}

for (const marker of [
  "https://api.github.com/repos/RojhatToptamus/monknot/releases/latest",
  "browser_download_url",
  "dataset.directDownload",
]) {
  if (!script.includes(marker)) throw new Error(`Missing direct-download behavior: ${marker}`);
}

const requiredPages = [
  {
    name: "support",
    html: supportHTML,
    markers: [
      "<title>Monknot Support: Files, PDFs, and Terminal</title>",
      'name="application-name" content="Monknot"',
      'content="Get help with file access, PDF search, terminal errors, feedback, and bug reports in Monknot."',
      'property="og:title" content="Monknot Support: Files, PDFs, and Terminal"',
      'property="og:description" content="Get help with file access, PDF search, terminal errors, feedback, and bug reports in Monknot."',
      'name="twitter:title" content="Monknot Support: Files, PDFs, and Terminal"',
      'name="twitter:description" content="Get help with file access, PDF search, terminal errors, feedback, and bug reports in Monknot."',
      'property="og:image:type" content="image/jpeg"',
      'property="og:image:alt" content="Monknot in split view in dark mode, Markdown source beside the rendered preview."',
      'name="twitter:image:alt" content="Monknot in split view in dark mode, Markdown source beside the rendered preview."',
      'name="robots" content="index, follow, max-image-preview:large"',
      'rel="canonical" href="https://monknot.app/support"',
      'property="og:url" content="https://monknot.app/support"',
      'name="twitter:card" content="summary_large_image"',
      "Monknot Support",
      'href="mailto:support@monknot.app"',
      "Steps that reproduce the problem",
      "Common problems",
      "Monknot Privacy Policy",
      'href="/privacy"',
    ],
  },
  {
    name: "privacy",
    html: privacyHTML,
    markers: [
      "<title>Monknot Privacy Policy: Local Files and App Data</title>",
      'name="application-name" content="Monknot"',
      "Read how Monknot handles local files, writing assistance, terminal data, software updates, website analytics, and support email.",
      'property="og:title" content="Monknot Privacy Policy: Local Files and App Data"',
      'property="og:description" content="Read how Monknot handles local files, writing assistance, terminal data, software updates, website analytics, and support email."',
      'name="twitter:title" content="Monknot Privacy Policy: Local Files and App Data"',
      'name="twitter:description" content="Read how Monknot handles local files, writing assistance, terminal data, software updates, website analytics, and support email."',
      'property="og:image:type" content="image/jpeg"',
      'property="og:image:alt" content="Monknot in split view in dark mode, Markdown source beside the rendered preview."',
      'name="twitter:image:alt" content="Monknot in split view in dark mode, Markdown source beside the rendered preview."',
      'name="robots" content="index, follow, max-image-preview:large"',
      'rel="canonical" href="https://monknot.app/privacy"',
      'property="og:url" content="https://monknot.app/privacy"',
      'name="twitter:card" content="summary_large_image"',
      "Last updated: August 26, 2026",
      "Files and Documents",
      "Local Application Data",
      "Writing Assistance",
      "Terminal Sessions",
      "Network Connections",
      "Software Updates",
      "Analytics and Crash Reporting",
      "Data Sharing",
      "Children’s Privacy",
      'href="mailto:support@monknot.app"',
    ],
  },
];

for (const page of requiredPages) {
  for (const marker of page.markers) {
    if (!page.html.includes(marker)) throw new Error(`Missing ${page.name} page element: ${marker}`);
  }
  if (!page.html.includes('href="/" aria-label="Monknot home"')) throw new Error(`${page.name} page must link back to the homepage.`);
  if (!page.html.includes('src="page.js"')) throw new Error(`${page.name} page must load appearance behavior.`);
}

for (const marker of [
  "aspect-ratio: 3860 / 2540",
  "left: 10.829%",
  "top: 11.339%",
  "width: 78.342%",
  "height: 77.323%",
  "max-width: 1120px",
  "height: 56px",
]) {
  if (!styles.includes(marker)) throw new Error(`Supplied geometry changed: ${marker}`);
}

if ((html.match(/class="product-shot/g) ?? []).length !== 10) throw new Error("Expected eight screenshots and two writing-assistance demos.");
if ((html.match(/role="tab"/g) ?? []).length !== 5) throw new Error("Expected five product tabs.");
const writingMedia = [...html.matchAll(/<img class="product-shot" data-view="writing"[^>]+>/g)].map((match) => match[0]);
if (writingMedia.length !== 2 || writingMedia.some((media) => !media.includes('width="1600" height="1039"'))) {
  throw new Error("Writing-assistance media must keep its fixed 1600 by 1039 dimensions.");
}

if (themeCatalog.sourceVersion !== "monknot-theme-v4" || themeCatalog.light?.length !== 19 || themeCatalog.dark?.length !== 30) {
  throw new Error("Expected the complete canonical catalog of 19 light and 30 dark presets.");
}

const themeIDs = new Set();
for (const theme of [...themeCatalog.light, ...themeCatalog.dark]) {
  if (themeIDs.has(theme.id)) throw new Error(`Duplicate theme preset: ${theme.id}`);
  themeIDs.add(theme.id);
  for (const key of ["surface", "ink", "accent", "added", "skill"]) {
    if (!/^#[0-9a-f]{6}$/i.test(theme[key])) throw new Error(`Invalid ${key} color for ${theme.id}`);
  }
}

for (const marker of ['let previewMode = "light";', 'event.key === "ArrowDown"', 'event.key === "ArrowUp"', "event.preventDefault();", "preventScroll: true"]) {
  if (!script.includes(marker)) throw new Error(`Missing theme keyboard behavior: ${marker}`);
}

for (const marker of ['window.matchMedia("(prefers-reduced-motion: reduce)")', "shot.dataset.animatedSrc", 'reducedMotion.addEventListener("change", renderProductView)', 'writingDemoToggle.addEventListener("click"']) {
  if (!script.includes(marker)) throw new Error(`Missing writing-demo behavior: ${marker}`);
}


for (const marker of ["dataset.siteTheme", 'aria-pressed', 'theme-color']) {
  if (!pageScript.includes(marker)) throw new Error(`Missing legal-page appearance behavior: ${marker}`);
}

const localReferences = [html, supportHTML, privacyHTML].flatMap((pageHTML) =>
  Array.from(pageHTML.matchAll(/(?:src|href)="((?!https?:|mailto:|#)[^"]+)"/g), (match) => match[1])
);
await Promise.all(
  localReferences
    .filter((file) => file !== "/" && file !== "/support" && file !== "/privacy" && !file.startsWith("/_vercel/"))
    .map((file) => access(resolve(root, file.replace(/^\//, ""))))
);

console.log(`Checked ${expectedAssets.size} assets, complete SEO metadata, five product views backed by 10 media elements, 49 theme presets, the direct-download flow and its releases-page fallback, support and privacy routes, and deployment files.`);
