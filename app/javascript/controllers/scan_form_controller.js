import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["button", "feedback"]
  static values = { running: Boolean }

  connect() {
    this.applyState(this.runningValue)
  }

  submit(event) {
    if (this.runningValue || this.buttonTarget.disabled) {
      event.preventDefault()
      return
    }

    this.runningValue = true
    this.applyState(true)
  }

  reset() {
    this.applyState(this.runningValue)
  }

  applyState(running) {
    this.buttonTarget.disabled = running
    this.buttonTarget.textContent = running ? "Scanning…" : "Refresh resources"
    this.feedbackTarget.textContent = running ? "Scan in progress. This may take a moment." : ""
  }
}
