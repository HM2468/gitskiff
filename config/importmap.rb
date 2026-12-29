# Pin npm packages by running ./bin/importmap

pin 'application'
pin 'lib/tooltip_dismissal', to: 'lib/tooltip_dismissal.js'
pin 'lib/avatar', to: 'lib/avatar.js'
pin 'lib/debounce', to: 'lib/debounce.js'
pin 'lib/time_format', to: 'lib/time_format.js'
pin 'lib/anchor_links', to: 'lib/anchor_links.js'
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

# Third-party packages are vendored under vendor/javascript (no CDN at
# runtime, so private-network deployments work offline); versions and the
# update procedure are in vendor/javascript/README.md.

# flatpickr date picker
pin 'flatpickr' # @4.6.13

# sortablejs drag-and-drop (sprint planning)
pin 'sortablejs' # @1.15.6

# Chart.js (team dashboard charts): single-file bundle, bin/vendor-frontend
pin 'chart.js/auto', to: 'chart.js--auto.js' # @4.5.0

# CodeMirror 6 and its dependency graph
pin 'codemirror' # @6.0.2
pin '@codemirror/autocomplete', to: '@codemirror--autocomplete.js' # @6.20.4
pin '@codemirror/commands', to: '@codemirror--commands.js' # @6.11.1
pin '@codemirror/lang-css', to: '@codemirror--lang-css.js' # @6.3.1
pin '@codemirror/lang-html', to: '@codemirror--lang-html.js' # @6.4.12
pin '@codemirror/lang-javascript', to: '@codemirror--lang-javascript.js' # @6.2.5
pin '@codemirror/lang-markdown', to: '@codemirror--lang-markdown.js' # @6.5.2
pin '@codemirror/language', to: '@codemirror--language.js' # @6.13.1
pin '@codemirror/lint', to: '@codemirror--lint.js' # @6.9.8
pin '@codemirror/search', to: '@codemirror--search.js' # @6.7.2
pin '@codemirror/state', to: '@codemirror--state.js' # @6.7.6
pin '@codemirror/streamparser', to: '@codemirror--streamparser.js' # @6.0.0
pin '@codemirror/view', to: '@codemirror--view.js' # @6.43.15
pin '@lezer/common', to: '@lezer--common.js' # @1.5.6
pin '@lezer/css', to: '@lezer--css.js' # @1.3.9
pin '@lezer/highlight', to: '@lezer--highlight.js' # @1.2.5
pin '@lezer/html', to: '@lezer--html.js' # @1.3.13
pin '@lezer/javascript', to: '@lezer--javascript.js' # @1.5.6
pin '@lezer/lr', to: '@lezer--lr.js' # @1.4.12
pin '@lezer/markdown', to: '@lezer--markdown.js' # @1.8.1
pin '@marijn/find-cluster-break', to: '@marijn--find-cluster-break.js' # @1.0.4
pin 'crelt' # @1.0.7
pin 'style-mod' # @4.1.5
pin 'w3c-keyname' # @2.2.8

# CodeMirror legacy modes (@6.5.5, bin/vendor-frontend), imported on demand
# per file language by code_editor_controller — never preloaded
pin_all_from 'vendor/javascript/codemirror-legacy-modes', under: '@codemirror/legacy-modes/mode',
             to: 'codemirror-legacy-modes', preload: false
