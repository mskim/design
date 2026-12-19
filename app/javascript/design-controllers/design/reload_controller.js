import { Controller } from "@hotwired/stimulus"

// Reloads the page a few seconds after it appears: the theme page's publishing panel carries it
// while a Check or Publish runs. Under Turbo it is a replacing visit (no history entry per poll);
// leaving the page (disconnect) cancels it.
export default class extends Controller {
  connect() {
    this.timer = setTimeout(() => {
      if (window.Turbo) {
        window.Turbo.visit(window.location.href, { action: "replace" })
      } else {
        window.location.reload()
      }
    }, 5000)
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
