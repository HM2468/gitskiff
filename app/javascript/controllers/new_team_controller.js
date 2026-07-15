import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "nameInput", "pathInput", "pathFeedback", "descInput", "descCount",
    "ownerId", "ownerAvatar", "ownerLabel", "userSearch", "userList", "userItem"
  ]
  static values = { checkPathUrl: String, usersUrl: String }

  #debounceTimer = null
  #userSearchTimer = null
  #usersLoaded = false

  syncPath(e) {
    if (this.pathInputTarget.dataset.touched === "true") return

    this.pathInputTarget.value = this.#slug(e.target.value)
    this.debouncedCheckPath()
  }

  markPathTouched() {
    this.pathInputTarget.dataset.touched = "true"
  }

  debouncedCheckPath() {
    clearTimeout(this.#debounceTimer)
    this.#debounceTimer = setTimeout(() => this.#checkPath(), 400)
  }

  async #checkPath() {
    const path = this.pathInputTarget.value.trim()
    const feedback = this.pathFeedbackTarget

    if (!path) {
      feedback.textContent = ""
      return
    }

    const url = new URL(this.checkPathUrlValue, window.location.origin)
    url.searchParams.set("ns", path)

    try {
      const res = await fetch(url, { headers: { Accept: "application/json" } })
      const data = await res.json()
      feedback.textContent = data.message
      feedback.className = `text-xs mt-1 ${data.available ? "text-green-600" : "text-red-600"}`
    } catch {
      feedback.textContent = ""
    }
  }

  countDesc() {
    const len = this.descInputTarget.value.length
    this.descCountTarget.textContent = this.descCountTarget.textContent.replace(/^\d+/, len)
  }

  selectOwner(e) {
    const item = e.currentTarget

    this.ownerIdTarget.value = item.dataset.userId
    this.ownerLabelTarget.textContent = item.dataset.userName

    const avatar = item.querySelector("[data-user-avatar]")
    if (avatar) this.ownerAvatarTarget.innerHTML = avatar.innerHTML

    item.parentElement.querySelectorAll("[data-new-team-target~='userItem']").forEach((el) => {
      const selected = el === item
      el.classList.toggle("selected", selected)
      el.querySelector(".check-icon")?.classList.toggle("invisible", !selected)
    })

    if (this.hasUserSearchTarget) {
      this.userSearchTarget.value = ""
    }

    this.#usersLoaded = false
    this.#hideDropdown(item)
  }

  loadUsers() {
    if (this.#usersLoaded) return

    this.#fetchUsers("")
  }

  searchUsers(e) {
    clearTimeout(this.#userSearchTimer)
    this.#userSearchTimer = setTimeout(() => this.#fetchUsers(e.currentTarget.value.trim()), 250)
  }

  #slug(value) {
    return value
      .toLowerCase()
      .replace(/\s+/g, "-")
      .replace(/[^a-z0-9_-]/g, "")
  }

  #hideDropdown(item) {
    item.closest("[data-dropdown-target='menu']")?.classList.add("hidden")
  }

  async #fetchUsers(query) {
    const url = new URL(this.usersUrlValue, window.location.origin)
    if (query) url.searchParams.set("q", query)
    url.searchParams.set("per_page", "50")

    this.#renderUserListLoading()

    try {
      const res = await fetch(url, { headers: { Accept: "application/json" } })
      const data = await res.json()
      this.#renderUserList(data.items || [])
      this.#usersLoaded = true
    } catch {
      this.#renderUserList([])
    }
  }

  #renderUserListLoading() {
    if (!this.hasUserListTarget) return

    this.userListTarget.innerHTML = `<div class="px-3 py-2 text-xs text-gray-400">${this.userListTarget.dataset.loadingText}</div>`
  }

  #renderUserList(users) {
    if (!this.hasUserListTarget) return

    this.userListTarget.innerHTML = ""

    if (users.length === 0) {
      const empty = document.createElement("div")
      empty.className = "px-3 py-2 text-xs text-gray-400"
      empty.textContent = this.userListTarget.dataset.emptyText
      this.userListTarget.appendChild(empty)
      return
    }

    users.forEach((user) => {
      this.userListTarget.appendChild(this.#buildUserItem(user))
    })
  }

  #buildUserItem(user) {
    const selected = String(user.id) === String(this.ownerIdTarget.value)
    const button = document.createElement("button")
    button.type = "button"
    button.className = `dropdown-item w-full text-left ${selected ? "selected" : ""}`
    button.dataset.action = "click->new-team#selectOwner"
    button.dataset.newTeamTarget = "userItem"
    button.dataset.userId = user.id
    button.dataset.userName = user.name

    const avatar = document.createElement("span")
    avatar.className = "flex-shrink-0"
    avatar.dataset.userAvatar = ""
    avatar.innerHTML = user.avatar_html || ""

    const text = document.createElement("span")
    text.className = "min-w-0 flex-1"

    const name = document.createElement("span")
    name.className = "block truncate font-medium"
    name.textContent = user.name

    const username = document.createElement("span")
    username.className = "block truncate text-xs text-gray-400"
    username.textContent = `@${user.username}`

    const check = document.createElement("i")
    check.className = `ri-check-line check-icon text-sm ml-auto flex-shrink-0 ${selected ? "" : "invisible"}`

    text.append(name, username)
    button.append(avatar, text, check)
    return button
  }
}
