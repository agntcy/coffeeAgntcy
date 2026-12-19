import { expect, test } from "./fixtures"

test("the dropdown lists the suggested prompts that the exchange serves", async ({
  page,
  manifest,
}) => {
  await page.goto("/")

  await page.getByRole("button", { name: "Suggested Prompts" }).click()

  const items = page.getByRole("menuitem")
  await expect(items).toHaveCount(manifest.prompts.length)
  for (const prompt of manifest.prompts) {
    await expect(
      page.getByRole("menuitem", { name: prompt.text }),
    ).toBeVisible()
  }
})
