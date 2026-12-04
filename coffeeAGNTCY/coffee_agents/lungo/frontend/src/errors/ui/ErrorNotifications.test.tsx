/**
 * Copyright AGNTCY Contributors (https://github.com/agntcy)
 * SPDX-License-Identifier: Apache-2.0
 **/

import { ThemeMode, ThemeProvider } from "@open-ui-kit/core"
import { fireEvent, render, screen } from "@testing-library/react"
import { beforeEach, describe, expect, it } from "vitest"
import ErrorNotifications from "./ErrorNotifications"
import { useErrorNotificationStore } from "./errorNotificationStore"

const renderNotifications = () =>
  render(
    <ThemeProvider>
      <ErrorNotifications />
    </ThemeProvider>,
  )

describe("ErrorNotifications", () => {
  beforeEach(() => {
    useErrorNotificationStore.setState({ notifications: [] })
  })

  it("renders nothing when the queue is empty", () => {
    const { container } = renderNotifications()
    expect(container).toBeEmptyDOMElement()
  })

  it("renders queued notifications with alert semantics", () => {
    useErrorNotificationStore.setState({
      notifications: [
        {
          id: "n1",
          severity: "error",
          title: "Request failed",
          message: "Menu is unavailable",
          source: "/api/catalog",
        },
      ],
    })

    renderNotifications()

    expect(
      screen.getByRole("region", { name: "Application notifications" }),
    ).toBeInTheDocument()
    expect(screen.getByRole("alert")).toHaveTextContent("Request failed")
    expect(screen.getByRole("alert")).toHaveTextContent("Menu is unavailable")
  })

  it.each([
    [ThemeMode.Light, "rgb(251, 252, 254)", "rgb(192, 36, 76)"],
    [ThemeMode.Dark, "rgb(24, 48, 86)", "rgb(238, 191, 203)"],
  ] as const)(
    "paints an opaque surface in %s mode and keeps the status text",
    (mode, backgroundColor, color) => {
      useErrorNotificationStore.setState({
        notifications: [
          {
            id: "n1",
            severity: "error",
            title: "Request failed",
            message: "Network error. Please check your connection.",
          },
        ],
      })

      render(
        <ThemeProvider defaultMode={mode}>
          <ErrorNotifications />
        </ThemeProvider>,
      )

      const alert = screen.getByRole("alert")
      const style = window.getComputedStyle(alert)
      expect(style.backgroundColor).toBe(backgroundColor)
      expect(style.color).toBe(color)
    },
  )

  it("dismisses a notification when the close button is clicked", () => {
    useErrorNotificationStore.setState({
      notifications: [
        {
          id: "n1",
          severity: "warning",
          title: "Warning",
          message: "Topology is stale",
        },
      ],
    })

    renderNotifications()

    fireEvent.click(screen.getByRole("button", { name: "close" }))

    expect(useErrorNotificationStore.getState().notifications).toEqual([])
    expect(screen.queryByRole("alert")).not.toBeInTheDocument()
  })
})
