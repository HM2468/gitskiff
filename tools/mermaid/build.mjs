// Rebuild only when upgrading the vendored assets, never at application startup.
import { build } from "esbuild"
import { readFile, readdir, mkdir, writeFile } from "node:fs/promises"
import { fileURLToPath } from "node:url"
import path from "node:path"

const root = path.dirname(fileURLToPath(import.meta.url))
const output = path.resolve(root, "../../vendor/javascript/mermaid")
await mkdir(output, { recursive: true })
await build({
  entryPoints: [path.join(root, "entry.js")],
  outfile: path.join(output, "mermaid.bundle.js"),
  bundle: true,
  splitting: false,
  format: "esm",
  platform: "browser",
  target: ["es2022"],
  minify: true,
  legalComments: "eof",
})

// Ship the complete license texts, including transitive dependencies.
const lock = JSON.parse(await readFile(path.join(root, "package-lock.json"), "utf8"))
const notices = []
for (const [location, metadata] of Object.entries(lock.packages)) {
  if (!location) continue
  const directory = path.join(root, location)
  const files = await readdir(directory).catch(() => [])
  const licenses = files.filter((name) => /^(license|licence|copying|notice)([.-]|$)/i.test(name)).sort()
  for (const name of licenses) {
    const content = await readFile(path.join(directory, name), "utf8").catch(() => null)
    if (content) notices.push(`${location} @ ${metadata.version} — ${name}\n\n${content}`)
  }
}
await writeFile(
  path.join(output, "THIRD_PARTY_NOTICES.txt"),
  notices.join("\n\n----------------------------------------\n\n")
)
