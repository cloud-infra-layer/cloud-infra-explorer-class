import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { running: Boolean, interval: { type: Number, default: 3000 } }

  connect() {
    if (!this.runningValue) return

    this.timer = setTimeout(() => {
      window.location.reload()
    }, this.intervalValue)
  }

  disconnect() {
    if (this.timer) clearTimeout(this.timer)
  }
}
