import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  connect() {
    this.handleOutsideClick = (event) => {
      if (this.element.contains(event.target)) return
      this.closeAll()
    }
    this.handleKeydown = (event) => {
      if (event.key === "Escape") this.closeAll()
    }
    document.addEventListener("click", this.handleOutsideClick)
    document.addEventListener("keydown", this.handleKeydown)
  }

  disconnect() {
    document.removeEventListener("click", this.handleOutsideClick)
    document.removeEventListener("keydown", this.handleKeydown)
  }

  toggle(event) {
    const current = event.currentTarget
    if (!current.open) return

    this.popovers.forEach((details) => {
      if (details !== current) details.open = false
    })
  }

  closeAll() {
    this.popovers.forEach((details) => {
      details.open = false
    })
  }

  get popovers() {
    return this.element.querySelectorAll("details.filter-popover[open]")
  }
}
