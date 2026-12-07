import { expect, test } from "./fixtures"
import { pages } from "./pages/workflows"

test("the dropdown of the main page lists the prompts that the supervisor serves", async ({
  page,
  manifest,
}) => {
  await page.goto("/")

  await page
    .getByRole("region", { name: pages[0].workflow, exact: true })
    .getByRole("button", { name: pages[0].transport })
    .click()
  await page.getByRole("button", { name: "Suggested Prompts" }).click()

  for (const prompt of manifest.prompts) {
    await expect(
      page.getByRole("menu").getByText(prompt.text, { exact: true }),
    ).toBeVisible()
  }
  await expect(page.getByRole("menuitem")).toHaveCount(manifest.prompts.length)
})
