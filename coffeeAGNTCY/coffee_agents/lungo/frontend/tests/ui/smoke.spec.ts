import { expect, test } from "./fixtures"

test("the dropdown of the Publish Subscribe page lists the prompts that the auction supervisor serves", async ({
  page,
  manifest,
}) => {
  await page.goto("/")

  await page
    .getByRole("region", { name: "Publish Subscribe", exact: true })
    .getByRole("button", { name: "A2A SLIM" })
    .click()
  await page.getByRole("button", { name: "Suggested Prompts" }).click()

  for (const prompt of manifest.prompts) {
    await expect(
      page.getByRole("menu").getByText(prompt.text, { exact: true }),
    ).toBeVisible()
  }
  await expect(page.getByRole("menuitem")).toHaveCount(manifest.prompts.length)
})
