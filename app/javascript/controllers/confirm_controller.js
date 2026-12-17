import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { message: String }

  submit(event) {
    const prompt = this.messageValue || "Are you sure?"
    if (!window.confirm(prompt)) {
      event.preventDefault()
    }
  }
}
