import { mkdtempSync } from "node:fs"
import { tmpdir } from "node:os"
import { join, resolve } from "node:path"

import { startDevServer } from "../../../../ui_testkit/src/dev-server.mjs"
import { freePort } from "../../../../ui_testkit/src/ports.mjs"
import { startServe } from "../../../../ui_testkit/src/serve.mjs"

const FRONTEND_DIR = resolve(import.meta.dirname, "../..")
const LUNGO_DIR = resolve(FRONTEND_DIR, "..")
const REPO_ROOT = resolve(LUNGO_DIR, "../../..")

// Starts what the UI tests need and returns the teardown:
//   1. pytest in serve mode (or, against a kind cluster, scripts/kind/serve.bash,
//      which forwards the services of the cluster and writes the same manifest): the agents of one group, the supervisor of the group
//      and the agentic workflows API as real HTTP servers, with the manifest of
//      the served prompts and the VITE_* variables the frontend needs;
//   2. the dev server of the frontend, pointed at them.
// The URL of the frontend and the manifest file reach the tests through the
// environment, which the workers inherit.
export default async function globalSetup() {
  const workDir = mkdtempSync(join(tmpdir(), "lungo-ui-"))
  // Against a kind cluster (UI_CLUSTER_ROLE, set by `run_ui_tests.bash --cluster`)
  // the services allow the origins of the local dev setup, so the page is served
  // on the port 3000 they know (UI_VITE_PORT overrides it).
  const clusterRole = process.env.UI_CLUSTER_ROLE
  const vitePort = clusterRole ? Number(process.env.UI_VITE_PORT ?? 3000) : await freePort()
  const frontendUrl = `http://localhost:${vitePort}`

  const serve = await startServe({
    command: clusterRole ? join(REPO_ROOT, "scripts/kind/serve.bash") : "uv",
    args: clusterRole
      ? ["--role", clusterRole]
      : ["run", "pytest", "tests/integration/ui_serve", "-p", "no:cacheprovider", "-s"],
    cwd: LUNGO_DIR,
    env: {
      UI_SERVE_GROUP: process.env.UI_SERVE_GROUP ?? "auction",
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
