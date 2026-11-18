# Pin npm packages by running ./bin/importmap

pin 'application'
pin 'lib/tooltip_dismissal', to: 'lib/tooltip_dismissal.js'
pin 'lib/debounce', to: 'lib/debounce.js'
pin 'lib/time_format', to: 'lib/time_format.js'
pin 'flash', to: 'flash.js'
pin '@hotwired/turbo-rails', to: 'turbo.min.js'
pin '@hotwired/stimulus', to: 'stimulus.min.js'
pin '@hotwired/stimulus-loading', to: 'stimulus-loading.js'
pin_all_from 'app/javascript/controllers', under: 'controllers'
pin 'lib/mermaid_renderer', to: 'lib/mermaid_renderer.js'
pin 'lib/diagram_viewport', to: 'lib/diagram_viewport.js'
pin 'lib/mention_search', to: 'lib/mention_search.js'
pin 'lib/mention_completion', to: 'lib/mention_completion.js'
pin 'lib/mention_menu', to: 'lib/mention_menu.js'
pin 'lib/mention_picker', to: 'lib/mention_picker.js'
pin 'mermaid-local', to: 'mermaid/mermaid.bundle.js', preload: false

# flatpickr date picker
pin 'flatpickr', to: 'https://esm.sh/flatpickr@4.6.13'

# sortablejs drag-and-drop (sprint planning)
pin 'sortablejs', to: 'https://esm.sh/sortablejs@1.15.6'

# CodeMirror 6
pin 'codemirror',                to: 'https://esm.sh/codemirror@6.0.2'
pin '@codemirror/state',         to: 'https://esm.sh/@codemirror/state'
pin '@codemirror/view',          to: 'https://esm.sh/@codemirror/view'
pin '@codemirror/lang-markdown', to: 'https://esm.sh/@codemirror/lang-markdown'
pin '@codemirror/language',      to: 'https://esm.sh/@codemirror/language'
pin '@lezer/highlight',          to: 'https://esm.sh/@lezer/highlight'

# Chart.js (team dashboard charts)
pin 'chart.js/auto', to: 'https://esm.sh/chart.js@4.5.0/auto'
