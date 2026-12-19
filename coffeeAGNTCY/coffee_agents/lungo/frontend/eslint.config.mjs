import js from "@eslint/js"
import globals from "globals"
import reactHooks from "eslint-plugin-react-hooks"
import reactRefresh from "eslint-plugin-react-refresh"
import tseslint from "typescript-eslint"
import tsparser from "@typescript-eslint/parser"
import tsplugin from "@typescript-eslint/eslint-plugin"
import prettier from "eslint-plugin-prettier"
import prettierConfig from "eslint-config-prettier"
import noForbiddenDashes from "./eslint-rules/no-forbidden-dashes.mjs"

const localRulesPlugin = {
  rules: {
    "no-forbidden-dashes": noForbiddenDashes,
  },
}

export default [
  { ignores: ["dist", "node_modules", "src/api/generated/**"] },
  ...tseslint.configs.recommended,
  reactHooks.configs.flat.recommended,
  {
    files: ["**/*.{js,jsx,ts,tsx,mjs}"],
    languageOptions: {
      ecmaVersion: "latest",
      globals: {
        ...globals.browser,
        React: "readonly",
      },
      parser: tsparser,
      parserOptions: {
        ecmaFeatures: { jsx: true },
        sourceType: "module",
      },
    },
    plugins: {
      "react-refresh": reactRefresh,
      "@typescript-eslint": tsplugin,
      prettier: prettier,
      local: localRulesPlugin,
    },
    rules: {
      ...js.configs.recommended.rules,
      ...prettierConfig.rules,
      "prettier/prettier": "error",
      "local/no-forbidden-dashes": "error",

      "react-refresh/only-export-components": [
        "warn",
        { allowConstantExport: true },
      ],
      "no-useless-catch": "off",
      "no-dupe-keys": "error",
      "no-console": ["warn", { allow: ["warn", "error"] }],
      "no-unused-vars": "off",
      "@typescript-eslint/no-unused-vars": ["error"],
      "max-lines": ["warn", { max: 400 }],
    },
  },
  {
    files: [
      "vite.config.ts",
      "**/*.config.js",
      "**/logger.ts",
      "playwright.ui.config.ts",
      "tests/ui/**",
    ],
    languageOptions: {
      globals: {
        ...globals.browser,
        ...globals.node,
      },
    },
    rules: {
      "@typescript-eslint/no-require-imports": "off",
      "no-console": "off",
    },
  },
  {
    files: ["src/**/*.{js,jsx,ts,tsx}"],
    ignores: ["src/api/http/**"],
    rules: {
      "no-restricted-globals": [
        "error",
        {
          name: "fetch",
          message:
            "Use @/api/http (httpFetch, fetchJson, fetchNdjsonStream, fetchSse) instead of raw fetch.",
        },
      ],
    },
  },
  {
    files: ["**/*.{js,jsx,ts,tsx,mjs}"],
    ignores: ["**/logger.ts"],
    rules: {
      "no-restricted-syntax": [
        "error",
        {
          selector: "JSXAttribute[name.name='dangerouslySetInnerHTML']",
          message:
            "dangerouslySetInnerHTML can lead to XSS. Render user or API content as text only (e.g. {value}).",
        },
        {
          selector: "MemberExpression[property.name='innerHTML']",
          message:
            "innerHTML can lead to XSS. Render user or API content as text only (e.g. textContent or React text children).",
        },
        {
          selector: "MemberExpression[object.name='unsafeLogger']",
          message:
            "unsafeLogger may expose data in production. Use only for non-sensitive diagnostics; do not log PII, full responses, or raw payloads. Consider adding // unsafe-logger: <reason>.",
        },
      ],
    },
  },
  {
    files: [
      "**/useApp.ts",
      "**/useMainArea.ts",
      "**/agenticTopologyIdentityUiMap.ts",
    ],
    rules: {
      "max-lines": "off",
    },
  },
]
