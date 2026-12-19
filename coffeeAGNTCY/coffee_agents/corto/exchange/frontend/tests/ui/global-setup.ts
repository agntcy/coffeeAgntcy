import { mkdtempSync } from "node:fs"
import { tmpdir } from "node:os"
import { join, resolve } from "node:path"

import { startDevServer } from "../../../../../ui_testkit/src/dev-server.mjs"
import { freePort } from "../../../../../ui_testkit/src/ports.mjs"
import { startServe } from "../../../../../ui_testkit/src/serve.mjs"

const FRONTEND_DIR = resolve(import.meta.dirname, "../..")
const CORTO_DIR = resolve(FRONTEND_DIR, "../..")

// Starts what the UI tests need and returns the teardown:
//   1. pytest in serve mode: the infrastructure, the farm agent and the exchange
//      supervisor as a real HTTP server, with the manifest of the served prompts;
//   2. the dev server of the frontend, pointed at that exchange.
// The URL of the frontend and the manifest file reach the tests through the
// environment, which the workers inherit.
export default async function globalSetup() {
  const workDir = mkdtempSync(join(tmpdir(), "corto-ui-"))
  const vitePort = await freePort()
  const frontendUrl = `http://localhost:${vitePort}`

  const serve = await startServe({
    command: "uv",
    args: [
      "run",
      "pytest",
      "tests/integration/ui_serve",
      "-p",
      "no:cacheprovider",
      "-s",
    ],
    cwd: CORTO_DIR,
    env: {
      UI_EXCHANGE_PORT: String(await freePort()),
      UI_FRONTEND_ORIGIN: frontendUrl,
    },
    readyFile: join(workDir, "ready.json"),
  })

  let vite: Awaited<ReturnType<typeof startDevServer>>
  try {
    vite = await startDevServer({
      command: join(FRONTEND_DIR, "node_modules/.bin/vite"),
      args: ["--host", "127.0.0.1", "--port", String(vitePort), "--strictPort"],
      cwd: FRONTEND_DIR,
      env: serve.manifest.frontend_env,
      url: frontendUrl,
      logFile: join(workDir, "vite.log"),
    })
  } catch (error) {
    await serve.stop()
    throw error
  }

  process.env.UI_BASE_URL = frontendUrl
  process.env.UI_MANIFEST = serve.readyFile

  return async () => {
    await vite.stop()
    await serve.stop()
  }
}
