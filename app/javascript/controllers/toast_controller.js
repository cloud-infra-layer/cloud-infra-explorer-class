import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { autoDismiss: { type: Boolean, default: false }, delay: { type: Number, default: 7000 } }

  connect() {
    if (!this.autoDismissValue) return

    this.timer = setTimeout(() => {
      this.close()
    }, this.delayValue)
  }

  disconnect() {
    if (this.timer) clearTimeout(this.timer)
  }

  close() {
    this.element.remove()
  }
}
