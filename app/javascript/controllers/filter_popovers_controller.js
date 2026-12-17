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

    const panel = current.querySelector(".filter-popover-panel")
    if (!panel) return

    panel.style.left = ""
    panel.style.right = ""
    const rect = panel.getBoundingClientRect()
    if (rect.right > window.innerWidth - 12) {
      panel.style.left = "auto"
      panel.style.right = "0"
    }
    const adjusted = panel.getBoundingClientRect()
    if (adjusted.left < 12) {
      panel.style.right = "auto"
      panel.style.left = "0"
    }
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
