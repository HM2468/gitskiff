function escapeHtml(value) {
  return String(value).replace(
    /[&<>"']/g,
    (character) =>
      ({
        "&": "&amp;",
        "<": "&lt;",
        ">": "&gt;",
        '"': "&quot;",
        "'": "&#39;",
      })[character]
  )
}

export function avatarMarkup(user = {}, size, fallbackClasses = "text-white") {
  const letter = escapeHtml(Array.from(user.name || user.username || "?")[0].toUpperCase())
  const classes = `${size} rounded-full flex-shrink-0`
  const color = /^#[0-9a-f]{6}$/i.test(user.avatar_color) ? user.avatar_color : "#6B7280"
  const style = fallbackClasses === "text-white" ? ` style="background-color:${color}"` : ""
  const fallback = `<span class="${classes} inline-flex items-center justify-center text-xs font-bold select-none ${fallbackClasses}"${style}>${letter}</span>`
  if (!user.avatar_url || user.avatar_url.includes("no_avatar")) {
    return `<span data-avatar class="inline-flex flex-shrink-0">${fallback}</span>`
  }

  return `<span data-avatar class="inline-flex flex-shrink-0">
    <img src="${escapeHtml(user.avatar_url)}" alt="" class="${classes} object-cover"
         onerror="var fallback=this.nextElementSibling;this.replaceWith(fallback.firstElementChild);fallback.remove()">
    <span class="hidden">${fallback}</span>
  </span>`
}
