# Search boxes

Every search or filter text input of the app is driven by one Stimulus
controller, `search-box` (`app/javascript/controllers/search_box_controller.js`):
the user types, pauses, and the box searches. The rules for using it are in
coding_rules_frontend.md §F7. This page records the timing configuration — the values, where
each applies, why they are what they are, and how to retune and measure them.

## Configuration

The two numbers are constants at the top of the controller:

| Constant | Value | Applies to | A search |
|----------|-------|------------|----------|
| `SEARCH_DELAY` | 300 ms | a box whose results change in place | announces `search-box:search`; the consumer filters a list in the browser or fetches JSON |
| `FORM_SEARCH_DELAY` | 500 ms | a box that sends its form | announces the query, then submits — Turbo replaces the page with the results |

A box is on the form tier when it has `submit: true` and sits in a GET form:
`shared/_search_form` always, and `shared/_search_box` with `submit: true`
inside a larger GET filter form. Every other box — `shared/_search_box` alone,
or a filter row mounting the controller by hand — is on the in-place tier.
There is no per-page override: a page cannot pick its own delay. A search too
costly to run while typing takes `manual: true` instead and has no delay at all:
it is sent on Enter and on clearing only (repository code search,
`repos/code_search/show`).

### Where each tier is used

Form tier (every search navigates):

- `shared/_search_form`: the repository list (`repos/_repo_table`), branches,
  tags, the pull request list, team members, the team ticket list
  (`teams/_ticket_table`), the sprint planning backlog and the personal pull
  request and ticket lists (`users/home/_list_search`).
- `shared/_search_box` with `submit: true` in the admin filter forms: admin
  users and admin repositories.

In-place tier (no navigation):

- Fetching JSON: the header repository switcher menu (`repo-switcher`),
  go-to-file (`repo-file-search`), the reference pickers (`ref-selector`: the
  ref bar, compare, new pull request, the new branch / tag dialogs, …), the
  ticket pickers (`ticket-select`), the user picker in remote mode
  (`user-select` with `remote_url:`) and the knowledge-base tree search
  (`kb-tree`).
- Filtering in the browser: the diff browser and the commit page's file
  filter (`diff-file-filter`), the commit list filter (`list-filter`), the
  user picker with a local `users:` list, the sprint picker (`sprints-select`)
  and the new-repository .gitignore template filter (`new-repo`).

To list the call sites again:
`grep -rn "shared/search_form'" app/views` for the form tier,
`grep -rn 'data-controller="search-box"' app/views` for the in-place one.

## Why these values

No single standard exists; published guidance depends on what the wait
triggers.

- In-place suggestion lists: 200–300 ms. Algolia's Autocomplete docs call
  200 ms the preferred debounce and warn that delays over 300 ms start
  degrading the experience; Select2's AJAX example waits 250 ms.
- A request that navigates the page: 300–500 ms, with 500 ms a commonly cited
  starting point (UX StackExchange).
- Upper bound: NN/g's response-time limits — 0.1 s feels instant, and a new
  page must appear within 1 s for the navigation to feel fluid. A form box's
  budget is therefore pause + server response + render < 1 s.
- Lower bound: typing speed. At 30–40 words per minute (Algolia's figures) a
  keystroke arrives every 300–400 ms, so a shorter pause fires in the middle
  of a word, and a debounce under 200 ms saves no requests at all.

300 ms is the top of the in-place range: long enough not to search on every
keystroke, short enough not to feel laggy. 500 ms is the common starting
point for a server round trip that replaces the whole page, where a premature
submit also costs a navigation.

Sources:
[Algolia — Debouncing sources](https://www.algolia.com/doc/ui-libraries/autocomplete/guides/debouncing-sources),
[Select2 — AJAX data sources](https://select2.org/data-sources/ajax),
[UX StackExchange — How long should the debounce timeout be?](https://ux.stackexchange.com/questions/95336/how-long-should-the-debounce-timeout-be),
[NN/g — Powers of 10: Time Scales in User Experience](https://www.nngroup.com/articles/powers-of-10-time-scales-in-ux/),
[NN/g — User Intent Affects Filter Design](https://www.nngroup.com/articles/filter-design/).

## The other timings

- **Enter** searches at once. On a form box a query already on screen is sent
  again (a refresh); otherwise Enter only shortens the wait.
- **Clear** (the clear button, or Escape in a box with text) searches the
  empty query at once and keeps the focus in the box.
- **Turbo's progress bar** appears only for a visit longer than its
  `progressBarDelay` (500 ms by default). That is why a form box shows no
  spinner of its own: a request slower than the pause is covered by the bar,
  a faster one needs nothing.
- **Typing across the navigation**: text typed while a form box's page loads
  is searched once the remaining part of its own 500 ms pause has passed,
  counted from the keystroke — the pause is not restarted on the new page.

## How the typing survives the page swap

A form box's search is a full Turbo visit, which would drop the focus, the
caret and every keystroke typed while the response loads. The controller
carries them over itself:

1. The form's `submit` records the pending search in a module-level
   `inFlight`: the form's `action`, the input's `name`, the query sent and the
   time of the last keystroke.
2. On `turbo:before-render` (the new body exists, the old one is still live)
   the live box's text, caret and focus state are copied into the matching
   box of the new body — but only when that box's `value` attribute equals
   the query that was sent. A page reached another way meanwhile (a link, a
   different query) takes nothing; a `turbo:visit` that restores a history
   entry drops the pending record.
3. The box that connects on the new page finds the record (same form action
   and input name), takes back the focus and the caret, and searches the
   newer text when its pause is over.

Two requirements follow for every form box:

- The results page must render the submitted query as the box's `value:` —
  that attribute is how the new page is recognized as the answer to the sent
  query.
- The box must keep the same `name` and form `action` before and after the
  search.

## Retuning

1. Change the constant in the controller — the only place the number exists.
2. In the same change, update the Behavior bullet of coding_rules_frontend.md §F7 and the
   table above.
3. Check in the browser, on a form box (a repository list) and on an in-place
   box (go-to-file):
   - type a word at normal speed: the results should be for the finished
     word — results for a prefix mean the pause is too short;
   - stop typing: the results should follow the pause without a further
     delay — a sluggish feel means it is too long;
   - from the last keystroke to rendered results: under 1 s on a form box;
   - on a form box, keep typing while the page loads: text, caret and focus
     survive the swap.

## Not implemented

Kept out on purpose; each needs a decision before it is added.

- **History entries**: every automatic submit of a form box is a Turbo
  `advance` visit, so it adds a browser history entry.
  `data-turbo-action="replace"` on `shared/_search_form` would make these
  visits replace the entry instead.
- **In-place results for list pages**: a form box reloads the whole page per
  search. Rendering the list inside a Turbo Frame would keep the page, the
  scroll and the focus in place — a per-page change to the list views.
- **Minimum query length**: waiting for two or more characters is a common
  request saver; rejected because Chinese queries are often one character.
- **An in-box spinner**: see the progress bar above.

## Files

- `app/javascript/controllers/search_box_controller.js` — the controller and
  the two constants.
- `app/views/shared/_search_form.html.erb`, `_search_box.html.erb`,
  `_search_clear_btn.html.erb` — the partials.
- `app/assets/tailwind/modules/forms.css` — `.search-box`.
- coding_rules_frontend.md §F7 — the rules for views and consumers.
