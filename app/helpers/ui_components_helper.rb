module UiComponentsHelper
  include UiIconsHelper

  # Design tokens (defined as CSS custom properties in modules/tokens.css)
  #
  #   --color-primary       #0969da   Primer accent blue (links, primary buttons)
  #   --color-primary-hover #0860ca   darker hover shade
  #   --color-success       #1a7f37   Primer success green (verified badges, copy success)
  #   --color-danger        #cf222e   Primer danger red (danger buttons, form errors)
  #   --color-warning       #9a6700   Primer attention amber (reserved for the status-badge pass)
  #   --color-info          = --color-primary (informative accents)
  #   --border-default      #9ca3af   gray-400 — default border for buttons
  #   --input-* family      the input surface colors (fill / hover / focus bg + ring /
  #                         disabled / error) — retinted per theme in themes.css
  #
  # CSS utility classes derived from tokens:
  #   .btn-primary          primary filled button
  #   .form-input           standard text input — filled flat surface, focus opens
  #                         to white with the shared ring (modules/forms.css)
  #   .form-textarea        standard textarea — same filled flat base, natural height
  #   .input-focus-within   wrapper div: opens to white + ring when any child input is focused

  # Renders a dropdown component backed by the Stimulus `dropdown` controller.
  #
  # Basic usage:
  #   <%= ui_dropdown(label: "Menu") do %>
  #     <a href="..." class="dropdown-item">Item</a>
  #   <% end %>
  #
  # With icon and active state:
  #   <%= ui_dropdown(label: @ref, icon: :branch, active: true) do %>…<% end %>
  #
  # Options:
  #   label:          trigger button text
  #   icon:           REMIX_ICONS key shown before label (optional)
  #   align:          :left (default) or :right — panel alignment
  #   width:          :sm | :md (default) | :lg — panel width class
  #   active:         boolean — adds .active style to trigger (highlight border/text)
  #   trigger_class:  extra CSS classes on the <button>
  #   menu_class:     extra CSS classes on the panel <div>
  #   wrapper_class:  extra CSS classes on the outer <div>
  #   wrapper_data:   extra data-* attrs on the outer <div>
  #   menu_data:      extra data-* attrs on the panel <div>
  def ui_dropdown(label: nil, icon: nil, align: :left, width: :md,
                  active: false, hover: false, trigger_class: nil, trigger_content: nil,
                  menu_class: nil, wrapper_class: nil,
                  wrapper_data: {}, menu_data: {}, &block)
    align_class = align.to_sym == :right ? 'right-0' : 'left-0'
    width_class = { sm: 'dropdown-menu-w-sm', lg: 'dropdown-menu-w-lg', full: 'dropdown-menu-w-full' }.fetch(width.to_sym, 'dropdown-menu-w-md')

    btn_classes = [ (trigger_content ? 'inline-flex items-center gap-1.5' : 'btn btn-md dropdown-trigger'), ('active' if active), trigger_class ].compact.join(' ')
    trigger = tag.button(type: 'button', class: btn_classes,
                         data: { action: 'click->dropdown#toggle' }) do
      if trigger_content
        concat(trigger_content)
      else
        concat(remix_icon(icon)) if icon
        concat(tag.span(label, data: { dropdown_target: 'triggerLabel' })) if label
        concat(remix_icon(:chevron_down, extra_class: 'dropdown-caret'))
      end
    end

    # top-full: the wrapper is a flex container, and an absolutely positioned
    # child of one takes its static position from align-items (vertically
    # centered), not from the flow — without this the menu floats up over the
    # trigger instead of popping out below it.
    panel_classes = [ 'dropdown-menu', align_class, width_class, 'top-full', ('hidden'), menu_class ].compact.join(' ')
    menu_div = tag.div(class: panel_classes,
                       data: { dropdown_target: 'menu' }.merge(menu_data)) do
      block ? capture(&block) : ''.html_safe
    end

    # flex, not block: the trigger is an inline-level box, so in a block
    # wrapper it rides the text baseline and the strut's descent adds phantom
    # height below it (the header avatar sat visibly low in the bar). As a
    # flex item the trigger keeps its own height; items-center stops a
    # stretched wrapper (flex-1 in a row) from stretching the trigger.
    outer_classes = [ 'relative flex items-center', wrapper_class ].compact.join(' ')
    outer_data = { controller: 'dropdown' }.merge(hover ? { dropdown_hover_value: true } : {}).merge(wrapper_data)
    tag.div(class: outer_classes, data: outer_data) do
      concat(trigger)
      concat(menu_div)
    end
  end

  # Form select rendered as a dropdown menu (shared dropdown styling) backed
  # by a hidden input, so it submits like a native <select>.
  #
  # Usage:
  #   <%= ui_select_dropdown name: 'policy[mode]',
  #         options: [['Standard', 'standard'], ['Review', 'review']],
  #         selected: 'standard',
  #         input_data: { branch_protection_target: 'mode' } %>
  #
  # options: array of [label, value] pairs
  # option_html: optional callable (label, value) → the markup of one
  #             option's content (e.g. avatar + name); nil keeps the plain
  #             label. The trigger shows the same markup: it copies the nodes
  #             of the chosen option's marked content
  #             (select_dropdown_controller).
  # input_data: data attrs for the hidden input (targets/actions on value change)
  # borderless: legacy no-op — the form-input base is already the filled flat
  #             surface; kept so existing call sites keep working unchanged
  def ui_select_dropdown(name:, options:, selected: nil, id: nil, width: :md, input_data: {}, borderless: false, trigger_extra_class: nil, aria_label: nil, option_html: nil)
    selected_pair = options.find { |_l, v| v.to_s == selected.to_s } || options.first
    selected_html = option_html.call(*selected_pair) if option_html && selected_pair
    width_class = { sm: 'dropdown-menu-w-sm', lg: 'dropdown-menu-w-lg', full: 'dropdown-menu-w-full' }.fetch(width.to_sym, 'dropdown-menu-w-md')
    trigger_class = [ 'form-input', ('form-input-borderless' if borderless),
                      'flex items-center justify-between gap-2 text-left w-full', trigger_extra_class ].compact.join(' ')

    tag.div(class: 'relative', data: { controller: 'dropdown select-dropdown' }) do
      concat hidden_field_tag(name, selected_pair&.last, id:, data: { select_dropdown_target: 'input' }.merge(input_data))
      concat(tag.button(type: 'button',
                        id: ("#{id}-trigger" if id), aria: { label: aria_label },
                        class: trigger_class,
                        data: { action: 'click->dropdown#toggle' }) do
        concat tag.span(selected_html || selected_pair&.first, class: 'truncate min-w-0', data: { select_dropdown_target: 'label' })
        concat remix_icon(:chevron_down, extra_class: 'dropdown-caret flex-shrink-0')
      end)
      concat(tag.div(class: "dropdown-menu left-0 hidden #{width_class}", data: { dropdown_target: 'menu' }) do
        safe_join(options.map do |label, value|
          # Rich content sits in a marked node so the trigger copies exactly
          # that (hand-rolled menus put extra nodes next to their label)
          content = option_html&.call(label, value)
          tag.button((tag.span(content, data: { select_dropdown_label: true }) if content) || label, type: 'button',
                     class: [ 'dropdown-item w-full', ('selected' if value.to_s == selected_pair&.last.to_s) ].compact.join(' '),
                     data: { select_dropdown_target: 'option', value:, label:,
                             action: 'click->select-dropdown#select' })
        end)
      end)
    end
  end

  # Returns [text, css_color_class] for a key's last-used timestamp.
  def key_last_used(last_visited_at)
    return [ t('profiles.sshkeys.never_used'), 'text-gray-400' ] if last_visited_at.blank?

    days = ((Time.current - last_visited_at) / 1.day).floor
    text = if days < 7
      t('profiles.sshkeys.last_used_week')
           elsif days < 30
      t('profiles.sshkeys.last_used_weeks', n: (days / 7).floor)
           else
      t('profiles.sshkeys.last_used_months', n: (days / 30).floor)
           end
    color = days < 7 ? 'text-green-600' : 'text-gray-400'
    [ text, color ]
  end

  # CSS classes for a single item inside ui_dropdown
  def dropdown_item_class
    'dropdown-item'
  end

  # Returns the CSS class string for a button.
  # Useful when you need to apply button styles to a `link_to` or custom element.
  #
  # Variants: :primary, :secondary, :outline, :subtle, :tint, :ghost, :black, :danger, :danger-outline
  # Sizes:    :sm, :md (default), :lg
  #
  # Example:
  #   <%= link_to "Save", path, class: ui_button_class(:primary) %>
  def ui_button_class(variant = :primary, size: :md, full_width: false, extra_class: nil)
    [
      'btn',
      "btn-#{size}",
      "btn-#{variant}",
      ('w-full' if full_width),
      extra_class
    ].compact.join(' ')
  end

  # Renders a styled <button> (or <a> when href: is given).
  #
  # Usage:
  #   <%= ui_button("Save", variant: :primary, type: :submit) %>
  #   <%= ui_button("Delete", variant: :danger, icon: "ri-delete-bin-line") %>
  #   <%= ui_button("New repo", variant: :primary, href: new_repo_path) %>
  #   <%= ui_button(variant: :secondary) { "Custom <b>content</b>".html_safe } %>
  #
  # Options:
  #   variant:     :primary | :secondary | :outline | :subtle | :tint | :ghost | :black |
  #                :danger | :"danger-outline" (colors from the --btn-* theme tokens)
  #   size:        :sm | :md | :lg
  #   icon:        remix icon class string or REMIX_ICONS key (shown before label)
  #   href:        renders an <a> tag instead of <button>
  #   type:        button type attr (default "button")
  #   full_width:  boolean
  #   disabled:    boolean
  #   data:        hash of data-* attributes
  #   extra_class: additional CSS classes
  def ui_button(label = nil, variant: :primary, size: :md, icon: nil, href: nil,
                type: :button, full_width: false, disabled: false,
                data: {}, extra_class: nil, &block)
    classes = ui_button_class(variant, size:, full_width:, extra_class:)

    content = capture do
      concat(tag.i('', class: icon.to_s)) if icon
      if block
        concat(capture(&block))
      elsif label.present?
        concat(tag.span(label))
      end
    end

    if href
      tag.a(content, href:, class: classes, data:)
    else
      tag.button(content, type:, class: classes, disabled: disabled || nil, data:)
    end
  end

  # Renders a fallback avatar <div> for subjects without an uploaded image.
  # Style matches the site's button palette: dark background, white letter.
  #
  # Sizes: :sm (w-6), :md (w-8, default), :lg (w-12), :xl (w-24)
  #
  # Usage:
  #   <%= ui_avatar("H", size: :xl) %>
  AVATAR_LETTER_COLORS = {
    'A' => '#5B8DEF', 'B' => '#E8734A', 'C' => '#4DB89E',
    'D' => '#A66CCC', 'E' => '#E0A030', 'F' => '#4A90D9',
    'G' => '#D95B7A', 'H' => '#52A86B', 'I' => '#8C6FD4',
    'J' => '#D4823B', 'K' => '#3DAAB5', 'L' => '#C05C8A',
    'M' => '#5B9E5B', 'N' => '#7A6FCC', 'O' => '#CC8033',
    'P' => '#3B87C4', 'Q' => '#B85555', 'R' => '#4AAF7A',
    'S' => '#9B5FC4', 'T' => '#C49B30', 'U' => '#4472C4',
    'V' => '#C44444', 'W' => '#3DA882', 'X' => '#8855BB',
    'Y' => '#B89030', 'Z' => '#4488BB'
  }.freeze

  def ui_avatar(label, size: :md, extra_class: nil, title: nil)
    size_class, font_class, inline_style = case size.to_sym
                                           when :xs  then [ 'w-5 h-5',   'text-xs',  nil ]
                                           when :sm  then [ 'w-6 h-6',   'text-xs',  nil ]
                                           when :lg  then [ 'w-12 h-12', 'text-xl',  nil ]
                                           when :xl  then [ 'w-24 h-24', 'text-4xl', nil ]
                                           when :xxl then [ nil,         'text-5xl', 'width:144px;height:144px;' ]
                                           else           [ 'w-8 h-8',   'text-sm',  nil ]
                                           end

    letter   = label.to_s[0]&.upcase
    color_style = "background-color:#{ui_avatar_color(label)};"

    classes = [
      size_class, font_class,
      'rounded-full flex-shrink-0 flex items-center justify-center',
      'text-white font-bold select-none',
      extra_class
    ].compact.join(' ')

    tag.div(letter, class: classes, title:, style: [ inline_style, color_style ].compact.join)
  end

  def ui_image_avatar(url, label, size: :md, extra_class: nil, title: nil)
    fallback = ui_avatar(label.presence || '?', size:, extra_class:, title:)
    return fallback if url.blank? || url.include?('no_avatar')

    size_class = { xs: 'w-5 h-5', sm: 'w-6 h-6', md: 'w-8 h-8' }.fetch(size)
    image = image_tag(url, alt: label, title:,
      class: [size_class, 'rounded-full object-cover flex-shrink-0', extra_class].compact.join(' '),
      onerror: "var fallback=this.nextElementSibling;this.replaceWith(fallback.firstElementChild);fallback.remove()")
    safe_join([image, tag.div(fallback, class: 'hidden')])
  end

  # Letter-avatar background color for a label; shared by ui_avatar and JSON
  # endpoints that let the client render the same fallback avatar.
  # Blends the palette colors of the initials of up to 3 name segments
  # ("json wang" → J+W averaged) — plain first-letter lookup collides far
  # too often. Single-segment names (e.g. Chinese) fall back to one letter.
  def ui_avatar_color(label)
    letters = label.to_s.split.first(3).filter_map { |seg| seg[0]&.upcase }
    return '#6B7280' if letters.empty?

    # Non-A-Z initials (e.g. CJK names) map into the palette by codepoint,
    # so they still get stable, non-gray colors.
    palette = AVATAR_LETTER_COLORS.values
    colors  = letters.map { |letter| AVATAR_LETTER_COLORS[letter] || palette[letter.ord % palette.size] }

    channels = colors.map { |hex| hex.delete('#').scan(/../).map { |c| c.to_i(16) } }
    blended  = channels.transpose.map { |vals| vals.sum / vals.size }
    format('#%02X%02X%02X', *blended)
  end

  def _build_input_field(attr, f:, type:, opts:)
    if f
      # model-backed form: drop :value so the builder reads from f.object
      # unbound form (f.object nil): keep :value so the explicit value is rendered
      strip = f.object ? opts.except(:name, :type, :value) : opts.except(:name, :type)
      case type.to_sym
      when :password then f.password_field(attr, strip)
      when :email    then f.email_field(attr,    strip)
      when :number   then f.number_field(attr,   strip)
      else                f.text_field(attr,      strip)
      end
    else
      tag.input(**opts)
    end
  end
  private :_build_input_field

  def _resolve_input_ids(attr, f:, id:, name:, value:)
    object_name = f&.object_name.to_s
    input_id    = id || (object_name.present? ? "#{object_name}_#{attr}" : attr.to_s)
    input_name  = name || (object_name.present? ? "#{object_name}[#{attr}]" : attr.to_s)
    input_value = value || (f ? f.object.public_send(attr) : nil) rescue nil
    [ input_id, input_name, input_value ]
  end
  private :_resolve_input_ids

  # Single-line text/email/password/number input with optional label/hint/error.
  #
  # Usage:
  #   <%= ui_input(:username, label: "Username", placeholder: "e.g. john") %>
  #   <%= ui_input(:email, f: f, type: :email, hint: "We'll never share this.") %>
  #   <%= ui_input(:price, f: f, type: :number, error: @item.errors[:price].first) %>
  #
  # Options: f, type, label, hint, error, size (:sm|:md|:lg), required, disabled,
  #          placeholder, value, id, name, autofocus, autocomplete, data, extra_class
  def ui_input(attr, f: nil, type: :text, label: nil, hint: nil, error: nil,
               size: :md, required: false, disabled: false,
               placeholder: nil, value: nil, id: nil, name: nil,
               autofocus: false, autocomplete: nil, data: {}, extra_class: nil)
    input_id, input_name, input_value = _resolve_input_ids(attr, f:, id:, name:, value:)
    classes = _input_classes('form-input', size:, error: error.present?, extra_class:)
    opts = { id: input_id, name: input_name, type:, class: classes,
             placeholder:, value: input_value,
             disabled: disabled || nil, required: required || nil,
             autofocus: autofocus || nil, autocomplete:, data: }.compact
    field = _build_input_field(attr, f:, type:, opts:)
    _ui_field_wrap(field, label:, label_for: input_id, hint:, error:, required:)
  end

  # Multi-line textarea with optional label/hint/error.
  #
  # Usage:
  #   <%= ui_textarea(:bio, label: "Bio", rows: 3, placeholder: "...") %>
  #   <%= ui_textarea(:key, f: f, mono: true) %>
  #
  # Extra options: rows (default 3, matches the standard multi-line height
  # pinned by --control-height-textarea), mono (adds font-mono)
  def ui_textarea(attr, f: nil, label: nil, hint: nil, error: nil,
                  size: :md, required: false, disabled: false,
                  rows: 3, mono: false,
                  placeholder: nil, value: nil, id: nil, name: nil,
                  data: {}, extra_class: nil)
    input_id, input_name, input_value = _resolve_input_ids(attr, f:, id:, name:, value:)
    extra   = [ ('font-mono' if mono), extra_class ].compact.join(' ')
    classes = _input_classes('form-textarea', size:, error: error.present?, extra_class: extra.presence)
    opts    = { id: input_id, name: input_name, class: classes, rows:,
                placeholder:, disabled: disabled || nil,
                required: required || nil, data: }.compact
    field = f ? f.text_area(attr, opts.except(:name)) : tag.textarea(input_value.to_s, **opts)
    _ui_field_wrap(field, label:, label_for: input_id, hint:, error:, required:)
  end

  # Text input with a RemixIcon pinned to the left.
  #
  # Usage:
  #   <%= ui_input_with_icon(:email, icon: :lock, type: :email, label: "Email") %>
  #   <%= ui_input_with_icon(:repo, icon: "ri-git-repository-line", name: "repo[name]") %>
  #
  # `icon` accepts a REMIX_ICONS key or a full ri-* class string.
  # All ui_input options are supported.
  def ui_input_with_icon(attr, icon:, f: nil, type: :text, label: nil, hint: nil,
                         error: nil, size: :md, required: false, disabled: false,
                         placeholder: nil, value: nil, id: nil, name: nil,
                         autofocus: false, autocomplete: nil, data: {}, extra_class: nil)
    left_pad = { sm: 'pl-7', lg: 'pl-10' }.fetch(size.to_sym, 'pl-9')
    input_id, input_name, input_value = _resolve_input_ids(attr, f:, id:, name:, value:)
    classes = _input_classes('form-input', size:, error: error.present?,
                             extra_class: [ left_pad, extra_class ].compact.join(' '))
    opts = { id: input_id, name: input_name, type:, class: classes,
             placeholder:, value: input_value,
             disabled: disabled || nil, required: required || nil,
             autofocus: autofocus || nil, autocomplete:, data: }.compact
    raw_field = _build_input_field(attr, f:, type:, opts:)
    icon_el   = tag.i('', class: "#{REMIX_ICONS.fetch(icon.to_sym, icon.to_s)} text-sm text-gray-400 absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none")
    field     = tag.div(class: 'relative') { concat(icon_el); concat(raw_field) }
    _ui_field_wrap(field, label:, label_for: input_id, hint:, error:, required:)
  end

  # Text input with a static suffix tip on the right (e.g. ".example.com").
  #
  # Usage:
  #   <%= ui_input_with_tip(:domain, tip: ".example.com", label: "Subdomain") %>
  def ui_input_with_tip(attr, tip:, f: nil, label: nil, hint: nil, error: nil,
                        size: :md, required: false, disabled: false,
                        placeholder: nil, value: nil, id: nil, name: nil,
                        autofocus: false, autocomplete: nil, data: {}, extra_class: nil)
    right_pad = size.to_sym == :lg ? 'pr-28' : 'pr-24'
    input_id, input_name, input_value = _resolve_input_ids(attr, f:, id:, name:, value:)
    classes = _input_classes('form-input', size:, error: error.present?,
                             extra_class: [ right_pad, extra_class ].compact.join(' '))
    opts = { id: input_id, name: input_name, type: :text, class: classes,
             placeholder:, value: input_value,
             disabled: disabled || nil, required: required || nil,
             autofocus: autofocus || nil, autocomplete:, data: }.compact
    raw_field = f ? f.text_field(attr, opts.except(:name, :type, :value)) : tag.input(**opts)
    tip_el    = tag.span(tip, class: 'absolute right-3 top-1/2 -translate-y-1/2 text-sm text-gray-400 pointer-events-none select-none whitespace-nowrap')
    field     = tag.div(class: 'relative') { concat(raw_field); concat(tip_el) }
    _ui_field_wrap(field, label:, label_for: input_id, hint:, error:, required:)
  end

  # Pill-shaped search input with a leading search icon.
  #
  # Usage:
  #   <%= ui_search_input(placeholder: "Search repos...", value: params[:q]) %>
  #   <%= ui_search_input(size: :sm, full_width: true, data: { action: "input->search#filter" }) %>
  #
  # Options: name (default :q), placeholder, value, id, size (:sm|:md|:lg),
  #          full_width, data, extra_class
  def ui_search_input(name: :q, placeholder: 'Search...', value: nil, id: nil,
                      size: :md, full_width: false, data: {}, extra_class: nil)
    size_mod      = { sm: 'form-input-sm form-search-sm', lg: 'form-input-lg form-search-lg' }[size.to_sym]
    icon_size     = { sm: 'text-xs', lg: 'text-base' }.fetch(size.to_sym, 'text-sm')
    input_classes = [ 'form-input form-search', size_mod, extra_class ].compact.join(' ')
    wrapper_class = [ 'relative inline-flex items-center', ('w-full' if full_width) ].compact.join(' ')

    tag.div(class: wrapper_class) do
      concat(tag.i('', class: "ri-search-line #{icon_size} text-gray-400 absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none"))
      concat(tag.input(name:, id:, type: :search, value:,
                       placeholder:, class: input_classes,
                       data:, autocomplete: 'off'))
    end
  end

  # Search input with a clear (×) button that appears when there is a value.
  # Clicking the clear button navigates to `clear_url` (defaults to current path
  # with no query string) to reset the search.
  #
  # Usage:
  #   <%= ui_search_input_with_clear(
  #         value: params[:q],
  #         clear_url: repo_branches_path(@owner, @repo_path),
  #         placeholder: "Search branches…",
  #         size: :sm, full_width: true,
  #         data: { action: "input->branches-search#switchTab",
  #                 "branches-search-target": "input" }
  #       ) %>
  #
  # The × button is hidden when value is blank and shown when value is present.
  # Extra data-* attributes for the clear link can be passed via `clear_data:`.
  def ui_search_input_with_clear(name: :q, placeholder: 'Search...', value: nil, id: nil,
                                 size: :md, full_width: false, data: {}, extra_class: nil,
                                 clear_url: '#', clear_data: {})
    size_mod      = { sm: 'form-input-sm form-search-sm', lg: 'form-input-lg form-search-lg' }[size.to_sym]
    icon_size     = { sm: 'text-xs', lg: 'text-base' }.fetch(size.to_sym, 'text-sm')
    has_value     = value.present?
    # Add right padding when clear button is present so text never overlaps it
    right_pad     = 'pr-7'
    input_classes = [ 'form-input form-search search-with-clear', size_mod, right_pad, extra_class ].compact.join(' ')
    wrapper_class = [ 'relative inline-flex items-center', ('w-full' if full_width) ].compact.join(' ')

    tag.div(class: wrapper_class) do
      concat(tag.i('', class: "ri-search-line #{icon_size} text-gray-400 absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none"))
      concat(tag.input(name:, id:, type: :search, value:,
                       placeholder:, class: input_classes,
                       data:, autocomplete: 'off'))
      concat(tag.a(href: clear_url,
                   class: "absolute right-2.5 top-1/2 -translate-y-1/2 text-gray-400 hover:text-gray-600 transition-colors leading-none #{has_value ? '' : 'hidden'}",
                   data: { 'branches-search-target': 'clearBtn' }.merge(clear_data)) do
        tag.i('', class: 'ri-close-circle-fill text-sm leading-none')
      end)
    end
  end

  # Private helpers

  private

  # Input components
  # Base styles live in app/assets/tailwind/modules/forms.css:
  #   .form-input / .form-input-sm / .form-input-lg / .form-input-error
  #   .form-textarea / .form-label / .form-hint / .form-error-msg
  # Helpers here only assemble class names and HTML structure.

  def _input_classes(base, size:, error:, extra_class:)
    size_mod = { sm: 'form-input-sm', lg: 'form-input-lg' }[size.to_sym]
    [ base, size_mod, ('form-input-error' if error), extra_class ].compact.join(' ')
  end

  def _ui_field_wrap(field_html, label: nil, label_for: nil, hint: nil, error: nil, required: false)
    tag.div do
      if label.present?
        label_text = required ? safe_join([ label, ' ', tag.span('*', class: 'text-red-500') ]) : label
        concat(tag.label(label_text, for: label_for, class: 'form-label'))
      end
      concat(field_html)
      if error.present?
        concat(tag.p(error, class: 'form-error-msg'))
      elsif hint.present?
        concat(tag.p(hint, class: 'form-hint'))
      end
    end
  end
end
