# Row decorations, linked scrolling, read-only fields and RowPane

Host-facing reference for what `TextField`, `RowPane` and `IconMenu` take and
send. The widgets know nothing of what a decoration or a row stands for. A
side-by-side comparison of two texts, with a list of what differs beside it, is
the example used here.

"Put" means `Scenic.Scene.put_child(scene, id, value)`. "Event" means what the
parent's `handle_event/3` receives.

## 1. TextField: row decorations

### Init params

| Param | Value | Default |
|---|---|---|
| `decoration_source` | a `Scenic.PubSub` source publishing payloads | `nil` |
| `decoration_styles` | `%{kind => %{bg: color, strong: color}}`, plus `filler_bg: color` and `mark: color` | greys |

A payload already published when the field starts is in its first frame, and
`first_visible_line` counts its filler.

### Puts

| Put | Effect |
|---|---|
| `{:set_decorations, payload \| nil}` | the same as a publish on the source |
| `{:update_settings, %{decoration_styles: map}}` | replaces the styles in place |

### The payload

```elixir
%{
  line_count: 120,                      # lines in the text it was computed for
  fill:    %{14 => 3, 121 => 2},        # blank rows BEFORE line 14; line_count + 1 = after the last
  line_bg: %{12 => :removed},           # 1-based source line => kind
  ranges:  %{12 => [{4, 9, :removed}]}, # 0-based graphemes, end exclusive
  marks:   %{12 => "-"}                 # one character
}
```

All five keys are required (`%{}` for none); a payload missing one crashes the
field. `nil` takes the decorations away. An optional sixth key, `buffer_id`,
names the document (the field's `buffer_id`, the `uuid` of its store's snapshots):
a payload for a document other than the one shown is not used. Without it, two documents of equal length cannot be told apart.

Kinds are any atoms. `bg` is painted across the whole line, `strong` behind a
range; give both an alpha, `{r, g, b, a}`. A kind with no style is grey.

### Behaviour

- Filler is one flat rectangle per run, `filler_bg`, with no line numbers. The
  caret cannot stand on it: Up, Down and paging step over it, and a click goes
  to the nearest row with text (the lower one at a tie).
- Marks have a gutter column of their own, right of the numbers. It exists only
  while there are decorations and `show_line_numbers` is on. The text moves
  right by its width; the numbers do not move.
- A line background covers every wrapped row of its line. `fill` counts display
  rows, so two fields that wrap differently will not stay level: turn wrap off.
- A folded line hides its decorations and the filler before it.
- New decorations do not move what is being read: the caret's row keeps its
  height while the field is focused and the caret is on screen, else a field
  with `scroll_link` goes where the link last put it, else the top line stays.
  A field scrolled to the very top stays there. In a document that has just
  come back with its stored view, and when decorations go (`nil`), the link is
  not asked; in the first case the top line stays, caret or no caret.
- The view a store is sent (`:view_state`) does not count the filler above it,
  so it means the same line whatever decorations the document comes back with.

### While the host is behind

Editing moves the decorations at once: those below the edit shift with their
lines, those on deleted lines go, ranges on an edited line go. A change of more
than 200 lines drops them all. A payload whose `line_count` is not the text's is
not applied; it is kept, and applied if the text comes to match.

### Example

```elixir
TextField.add_to_graph(graph, %{
  id: :left, frame: frame, input_mode: :store_backed, source: text_source, dispatch: store,
  wrap_mode: :none, show_line_numbers: true, font: font,
  decoration_source: :left_decorations,
  decoration_styles: %{
    removed: %{bg: {200, 60, 60, 60}, strong: {220, 60, 60, 130}},
    filler_bg: {128, 128, 128, 40},
    mark: {150, 150, 150}
  }
}, id: :left)

Scenic.PubSub.publish(:left_decorations, payload)   # from the process that registered it
```

## 2. TextField: linked scrolling

| | |
|---|---|
| Param / `:update_settings` key | `scroll_link: true` (default `false`) |
| Event | `{:scrolled, id, %{offset_x: x, offset_y: y}}`, pixels |
| Put | `{:scroll_to, %{offset_x: x, offset_y: y}}` |

The event is sent when the user scrolls, by wheel, bar, key, caret or typing,
and when the layout moves under a focused field. `{:scroll_to, _}` is never
reported, nor is a change of document, so passing each side's event to the other
cannot echo. An offset past the end is clamped, remembered, and reached if the
content grows.

```elixir
def handle_event({:scrolled, :left, offsets}, _from, scene) do
  put_child(scene, :right, {:scroll_to, offsets})
  {:noreply, scene}
end
```

After changing the document in one field, align the other yourself. The put
`:report_scroll` makes a field send its `{:scrolled, …}` now, moved or not, and
passing that on as usual does it.
`{:scroll_to, _}` is not written back to the store as the user's own scrolling
is (`:view_state`).

## 3. TextField: read-only

| | |
|---|---|
| Param / `:update_settings` key | `read_only: true` (default `false`) |
| Event | `{:read_only_edit_attempt, id, action}` |

The field takes focus, and keeps its caret, navigation, selection by mouse and
keyboard, copy, find and go to line. Input that would edit, save (Ctrl+S) or
replace (Ctrl+H) is dropped where it becomes an action, by an allowlist, and the
parent gets the event, one per key press. `action` is what was refused (`:save`,
`:undo`, `{:replace_mode_requested, id}`, `{:insert, …}`), for a host that wants
to do it to another field. `editable: false` is something else: no
focus, no caret and no keyboard at all.

Only the field's own input is filtered. `{:action, action}` puts from the host
go through, and so does anything the store does.

```elixir
def handle_event({:read_only_edit_attempt, :left, _action}, _from, scene),
  do: {:noreply, show_status(scene, "This side cannot be edited")}
```

## 3a. TextField: for a host with two of them

| | |
|---|---|
| Param / `:update_settings` key | `folding: false` (default `true`) opens every fold, and refuses new ones by click, menu or action. The document's own folds are kept, follow its edits, stay in its stored view, and come back with `folding: true`, less any that would hide the caret |
| Param / `:update_settings` key | `host_keys: [{:key_down, [:alt]}]` (default `[]`): keys the field leaves alone, because the host has asked for `:key` too and acts on them. The modifiers are in alphabetical order |
| Put | `{:go_to, {line, col}}`: the caret there, and its line in the middle of the view though it was in sight already. Reported like any scroll |

What keeps the line at the top of the view where it is: wrapping or folding
switched in place, and folds that arrive from the store without an edit (a new
field hears of them with its first text, after `first_visible_line` was
applied). A caret that was in sight stays in sight, and that comes first.

A view that followed the caret somewhere is stored (`{:view_state, _}`) as one
that was scrolled is.

## 4. RowPane

`ScenicWidgets.RowPane`: a list or tree of rows under a header. The host sends
flat rows in display order, and sends them again to change anything; filtering,
sorting, building the tree and shutting branches are the host's.

### Params

| Param | Value | Required |
|---|---|---|
| `id` | names the pane in `{:focus_taken, id}` | yes |
| `frame` | `Widgex.Frame`; its pin must be where the component is translated to | yes |
| `model` | below | yes |
| `theme` | merged over the default | no |
| `focused` | `false` | no |
| `filter_text` | `""` | no |

### The model

Every key is required.

```elixir
%{
  rows: [row],
  selected_id: nil | term,
  busy?: false,                       # true fades the rows; they still answer
  header: %{
    lines: [%{text: "Working copy", tone: :text, id: nil}],  # an id makes it clickable
    close?: true,
    filter: nil | %{placeholder: "filter files…"},
    buttons: [%{id: :tree, glyph: "≡", tooltip: "Show as a tree", active?: false}]
  },
  empty: nil | %{text: "No differences", action: nil | %{id: :clear, label: "Clear the filter"}}
}
```

A header with nothing in it takes no room. `empty` is drawn when `rows` is `[]`.

```elixir
%{
  id: term,                  # unique
  label: "a.ex",             # too long: its start is kept
  sublabel: nil | "lib/x",   # a second line; too long: its end is kept
  depth: 0,
  kind: :leaf | :branch,
  expanded?: true,           # branches only
  badge: nil | %{text: "M", tone: :changed},          # before the label
  trailing: [%{text: "+12", tone: :added}],           # right-aligned
  marker: nil | :dot,                                 # before the badge
  struck?: false,
  check: nil | boolean,                               # nil: no box
  actions: [%{id: :undo, glyph: "↶", tooltip: "Undo"}]
}
```

All rows are one height: two lines if any row has a sublabel. Actions take the
trailing texts' place on the row under the pointer, and on the cursor's row while
the pane is focused. Glyphs must be in the theme's font, except `≡`, `▾` and
`▸`, which are drawn.

### Theme

Colours are `{r, g, b}`, without alpha. The font must be monospaced.

`background`, `header_background`, `border`, `text`, `dim_text`, `heading`,
`field_background`, `field_border`, `field_focus_border`, `text_selection`,
`row_hover`, `row_selected`, `row_cursor`, `marker`, `button_background`,
`button_active`, `button_text`, `scrollbar_color`, `font`, `font_size`,
`small_font_size`, `row_height`, `field_height`, `padding`, `indent`, `tones`;
and for tooltips `tooltip_bg`, `tooltip_border`, `tooltip_text`,
`tooltip_font_size`.

`tones` maps the model's tone atoms to colours. `:text`, `:dim` and `:heading`
exist without being given; any other tone that is missing crashes the pane.

### Puts

| Put | Effect |
|---|---|
| `{:set_model, model}` | everything above, replaced |
| `{:select, id \| nil}` | only `selected_id` |
| `{:set_filter, text}` | sets the filter's text, reporting nothing |
| `{:update_frame, frame}` | |
| `{:set_theme, theme}` | merged over the current one; `tones` is replaced whole |
| `:focus` | |
| `{:focus, :rows \| :filter}` | focus, saying where the keys go |
| `:blur` | |
| `:clear_hover` | the pointer has left the pane, and the Scenic in use does not say so (`:cursor_leave`) |

The pane keeps its own scroll, cursor, focus and filter text through all of
them. A row is scrolled to when `selected_id` changes, or when it first arrives
if it was selected before it was there.

### Events

| Event | When |
|---|---|
| `{:row_pane, :activate, id}` | a leaf is clicked, or Enter |
| `{:row_pane, :preview, id}` | Space on a leaf |
| `{:row_pane, :toggle, id}` | a branch is clicked, or Enter, Space, Left or Right on it |
| `{:row_pane, :check, id, boolean}` | the tick box is clicked; the value asked for |
| `{:row_pane, :action, row_id, action_id}` | |
| `{:row_pane, :header, id}` | a header line, a header button, or the empty message's action |
| `{:row_pane, :filter_changed, text}` | |
| `{:row_pane, :close}` | |
| `{:row_pane, :escape}` | Escape, on the rows or in the filter |
| `{:row_pane, :clipboard_error, operation, reason}` | from the filter field |
| `{:focus_taken, id}` | clicked without focus; it has taken it, so blur whatever had it |

The events do not say which pane sent them. A tick, a toggle and a filter show
nothing until the host sends the model again.

### Keys

| Key | On the rows | In the filter |
|---|---|---|
| Up, Down, Page Up, Page Down | move the cursor | go to the rows and move |
| Home, End | first, last row | the text's ends |
| Enter | activate or toggle | the same, for the cursor's row |
| Space | preview or toggle | a space |
| Left | shut a branch, else go to the parent | the caret |
| Right | open a branch, else go into it | the caret |
| Escape | `:escape` | `:escape` |
| Tab | to the filter | to the rows |
| a character, Backspace | to the filter, and typed there | edits |

After typing in the filter, the cursor is on the first row that comes back.
There are no keys for tick boxes, row actions or header buttons.

### Names in the semantic layer

| Id | What |
|---|---|
| `:row_pane_row_<id>` | a row (label; `value` is the badge's text) |
| `:row_pane_toggle_<id>` | a branch's triangle (`value`: open or not) |
| `:row_pane_check_<id>` | a tick box (`value`: ticked or not) |
| `:row_pane_action_<action_id>_<id>` | a row's action |
| `:row_pane_header_<id>` | a header line, button, or the empty message's action |
| `:row_pane_filter` | the filter (`value`: its text) |
| `:row_pane_close` | |

`<id>` is the row's id as text, the parts of a tuple joined by `_`, so
`{:file, "lib/a.ex"}` is `:"row_pane_row_file_lib/a.ex"`. Names over 255
characters are shortened. `RowPane.semantic_id({:row, id})` gives the name. Only
rows on screen have one. Each is an atom, as SearchPane's are.

### Example

```elixir
RowPane.add_to_graph(graph,
  %{id: :changes, frame: frame, model: model,
    theme: %{font: :ibm_plex_mono, tones: %{added: {120, 200, 120}}}},
  id: :changes, translate: frame.pin.point)

def handle_event({:row_pane, :filter_changed, text}, _from, scene) do
  put_child(scene, :changes, {:set_model, model(rows_matching(text))})
  {:noreply, assign(scene, filter: text)}
end
```

## 5. IconMenu

`icon: :vcs` draws a branch: two nodes on a line and a third leaving it to the
right. The bar is `length(menus) * theme.icon_button_size` wide and has no other
limit on menus; the host must make its frame that wide (175 for five at 35).

## 6. What it costs

Measured on the development machine; run the tests with `PERF=1` for your own.

TextField, 5,000 lines, 80 decorated places, 700 × 720
(`test/text_field_decorations_performance_test.exs`, no garbage collection in
the samples):

| | Plain | Decorated |
|---|---|---|
| A character typed, wrap off | 7.3 ms | 7.5 ms |
| Enter above every place, wrap off | 7.8 ms | 8.3 ms |
| One wheel event, wrap off | 0.65 ms | 0.73 ms |
| A character typed, word wrap | 7.2 ms | 7.4 ms |
| Enter above every place, word wrap | 7.8 ms | 8.1 ms |
| One wheel event, word wrap | 1.34 ms | 1.48 ms |
| A new payload with other filler | | 8.4 ms |

RowPane, 300 × 900, every row with a badge, two counts, a tick box and two
actions (`test/row_pane_performance_test.exs`):

| | 531 rows | 1,000 | 5,000 |
|---|---|---|---|
| Drawing the whole pane | 5.8 ms | 5.8 ms | 6.1 ms |
| New rows | 5.6 ms | 5.7 ms | 6.8 ms |
| Page Down | 5.8 ms | 5.7 ms | 5.8 ms |
| An arrow key | 0.4 ms | 0.3 ms | 0.3 ms |
| The pointer on another row | 0.2 ms | 0.2 ms | 0.2 ms |

A wheel notch costs about 0.3 ms, or about 6 ms on the notches that pass the
rows already drawn. These are the widget's own work, before Scenic compiles the
graph and the driver draws it.
