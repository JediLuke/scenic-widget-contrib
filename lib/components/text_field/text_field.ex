defmodule ScenicWidgets.TextField do
  @moduledoc """
  A multi-line text field component with support for both direct and external input modes.

  ## Features
  - Multi-line and single-line modes
  - Optional line numbers
  - Blinking cursor
  - Configurable fonts and colors
  - Transparent background support
  - Undo/redo support
  - Text selection and clipboard operations

  ## Input Modes - IMPORTANT!

  TextField supports three input modes that fundamentally change how it receives input.
  **Choosing the wrong mode will cause input routing problems!**

  ### `:direct` (default)

  TextField calls `request_input/2` and handles all keyboard input directly.
  The component receives `:key` and `:codepoint` events from Scenic.

  **Use when:** TextField is the primary/only text input in your scene.
  **Examples:** Simple forms, standalone text editors, Widget Workbench demos.

  ```elixir
  %{frame: frame, input_mode: :direct}  # or just omit, it's the default
  ```

  **⚠️ WARNING:** In `:direct` mode, TextField will intercept ALL keyboard input,
  including keyboard shortcuts! If your app has shortcuts like `space+k` that should
  be handled at the root scene level, those shortcuts will NOT work while TextField
  has focus because TextField grabs the keystrokes first.

  ### `:external`

  TextField does NOT request or handle keyboard input. It only renders text.
  The parent application is responsible for:
  1. Receiving keyboard input at a higher level (e.g., RootScene)
  2. Processing that input through its own state management (e.g., Fluxus/Redux)
  3. Updating the underlying buffer
  4. TextField re-renders when it receives buffer updates via PubSub

  **Use when:** Your app has its own input routing/state management system.
  **Examples:** Flamelex Kommander, Vim-mode editors, apps with global keyboard shortcuts.

  ```elixir
  %{frame: frame, input_mode: :external}
  ```

  **Flow in external mode:**
  ```
  Keyboard → RootScene → Fluxus/Redux → store → PubSub → TextField (render only)
  ```

  ### `:store_backed`

  TextField is a pure view over an external *store*: it captures raw input,
  translates it to semantic actions, dispatches them, and re-renders from the
  store's published snapshots. It holds no document state of its own (no local
  undo stacks) — render is a function of the snapshot.

  **Use when:** Document state lives outside the widget — an editor buffer
  process, a form store, anything that can publish snapshots.

  ```elixir
  %{frame: frame, input_mode: :store_backed,
    source: :my_source,             # Scenic.PubSub source publishing snapshots
    dispatch: pid_or_via_tuple}     # GenServer.cast target for actions
  ```

  #### The store contract

  This is the entire coupling between the widget (frontend) and the store
  (backend). Raw input never crosses this line — only semantic actions out,
  and snapshots in.

  **Snapshots** — whatever `source` publishes (and `Scenic.PubSub.get/1`
  returns) must be a map/struct with:

  - `data` — list of line strings
  - `cursor` — `%{line: pos_integer, col: pos_integer}`
  - `selection` — `%{start: %{line:, col:}, end: %{line:, col:}}`,
    `%{start: {l, c}, end: {l, c}}`, or `nil`
  - optional: `search_query`, `search_matches`, `search_current_index`

  **Actions** — the widget casts `{:action, [action]}` to `dispatch`, where
  action is one of the editing vocabulary, e.g.:

  - `{:insert, text, :at_cursor}` / `{:delete, :selection}` /
    `{:delete, :before_cursor}` / `{:delete, :after_cursor}`
  - `{:newline, :at_cursor}` / `{:newline, :no_indent}` — the second when the
    host has turned auto-indent off
  - `{:set_cursor, {line, col}}` / `{:move_cursor, direction}`
  - `{:select, ...}` / `:select_all` / `:clear_selection`
  - `{:select_to, {line, col}}` — extend (or start) the selection to an
    absolute position. Sent for Shift+Up/Down whenever word wrap or a fold is
    in effect: "one row up" is a fact about how the VIEW laid the text out,
    which the store cannot know, so the widget resolves it and sends the
    position rather than the direction. A store that does not implement it
    still gets correct unshifted movement, which arrives as `:set_cursor` for
    the same reason.
  - `:undo` / `:redo`
  - `{:search, query}` / `:find_next` / `:find_prev` / `:clear_search`
  - `{:replace, text}` / `{:replace_all, text}`

  Any store that speaks this contract can back a TextField; the widget knows
  nothing about how the store is implemented. The reference implementation is
  quillex's per-buffer store process.

  ## Not editable, and read-only

  - `editable: false` — a picture of text. The field asks for no keyboard
    input and takes no focus, so there is no caret, no keyboard selection, no
    copy and no find.
  - `read_only: true` — a document that may not be changed. The field takes
    focus like any other and keeps the caret, navigation, selection by mouse
    and keyboard, copy, find and go to line. Input that would edit, save or
    replace is dropped where it would become an action (an allowlist,
    `Reducer.read_only_allows?/1`), so none reaches the store, and the parent
    is told with `{:read_only_edit_attempt, id, action}`.

  `read_only` filters the field's own input only. Actions the host sends with
  `{:action, action}` go through: a store that must not change should refuse
  them itself.

  ## Row decorations

  A host can have rows drawn around the text (blank filler rows, line
  backgrounds, stronger spans within a line, a character in the gutter), for
  a side-by-side comparison, say:

  - `decoration_source` — a Scenic.PubSub source publishing payloads
    (`ScenicWidgets.TextField.Decorations`), or nil for none. The same payload
    can be sent with the put `{:set_decorations, payload | nil}`.
  - `decoration_styles` — `%{kind => %{bg: color, strong: color}}`, plus
    `:filler_bg`, `:mark`, `:collapsed_bg` and `:collapsed_text`, each a
    colour. Greys where nothing is given.

  A run of lines can also be collapsed to one row that says so. The host shows
  them again when it is told of a click on the row, or that the caret has come
  to a line inside (`:collapsed_clicked` and `:hidden_line_reached` below).

  Filler rows carry no line number, cannot hold the caret and are stepped
  over by Up and Down. Marks are drawn in a gutter column of their own, right
  of the line numbers, which is there only while there are decorations and
  only when `show_line_numbers` is on.

  ## Annotations

  A column left of the line numbers for short notes on runs of lines, there only
  while there are any (`ScenicWidgets.TextField.Annotations`), and only when
  `show_line_numbers` is on:

  - `annotation_source` — a Scenic.PubSub source publishing payloads, or nil for
    none; or the put `{:set_annotations, payload | nil}`.
  - `annotation_styles` — colours: `:text`, `:strong`, `:dim`, `:rule`,
    `:hover_bg`, `:tip_bg`, `:tip_border`, `:tip_text` and `:tip_dim`.

  A click in it is the host's: `{:annotation_clicked, id, line}`.

  ## Buttons over the rows

  Buttons at the right of the view, over marked runs of rows
  (`ScenicWidgets.TextField.RowButtons`): `button_source` publishes what is marked, or
  is nil for none, and `button_styles` says how they look. A press on one is the
  host's: `{:row_button, id, action, key}`.

  ## Linked scrolling

  With `scroll_link: true` the field sends its parent
  `{:scrolled, id, %{offset_x: x, offset_y: y}}` whenever the user scrolls it,
  by whatever means. The put `{:scroll_to, %{offset_x: x, offset_y: y}}` moves
  the view and is never reported, so a parent that passes each field's
  offsets to the other cannot set them off against each other.

  ## Line Modes

  - `:multi_line` (default) - Enter key inserts newline
  - `:single_line` - Enter key emits `{:enter_pressed, id, text}` event (for command bars)

  ## Basic Usage

      # Simple text editor (direct mode)
      graph
      |> TextField.add_to_graph(
        %{
          frame: Widgex.Frame.new(pin: {100, 100}, size: {400, 300}),
          initial_text: "Hello World!",
          input_mode: :direct
        },
        id: :my_editor
      )

      # Command bar in an app with global shortcuts (external mode)
      graph
      |> TextField.add_to_graph(
        %{
          frame: frame,
          mode: :single_line,
          input_mode: :external  # App routes input through its own system
        },
        id: :command_bar
      )

  ## Events (direct/store_backed modes only)

  - `{:text_changed, id, full_text}` - Text content changed
  - `{:focus_gained, id}` - TextField gained focus
  - `{:focus_lost, id}` - TextField lost focus
  - `{:enter_pressed, id, text}` - Enter pressed (single-line mode only)
  - `{:escape_pressed, id}` - Escape pressed
  - `{:save_requested, id, text}` - Ctrl+S pressed
  - `{:read_only_edit_attempt, id, action}` - an editing key in a `read_only` field
  - `{:scrolled, id, %{offset_x: x, offset_y: y}}` - the user scrolled (`scroll_link` only)
  - `{:collapsed_clicked, id, line}` - the row that stands for `line` and those after it
  - `{:hidden_line_reached, id, line}` - the caret is now on a line that is collapsed
  """

  use Scenic.Component, has_children: false
  require Logger

  alias ScenicWidgets.TextField.{Annotations, State, Renderer, Reducer, RowButtons}
  alias Scenic.Graph

  # How often a drag held past the view's edge scrolls on (QA B-115).
  @drag_autoscroll_ms 50

  # ===== VALIDATION =====

  @doc """
  Validate TextField initialization data.

  Accepts:
  - Widgex.Frame directly (Widget Workbench passes this)
  - Map with :frame key containing Widgex.Frame
  """
  def validate(%Widgex.Frame{} = frame) do
    # Widget Workbench passes frame directly - wrap it in a map
    {:ok, %{frame: frame}}
  end

  def validate(%{frame: %Widgex.Frame{}} = data) do
    {:ok, data}
  end

  def validate(data) do
    {:error, "TextField requires Widgex.Frame or map with :frame. Got: #{inspect(data)}"}
  end

  # ===== LIFECYCLE =====

  @doc """
  Initialize the TextField component.
  """
  def init(scene, data, _opts) do
    # Create initial state
    state = State.new(data)

    # For store_backed mode, hydrate from the store's retained Scenic.PubSub
    # snapshot (instant ETS read — no blocking GenServer call) and subscribe
    # for pushes. Subscribing also delivers the current retained value, so a
    # publish racing this init cannot be missed.
    state =
      if state.input_mode == :store_backed and state.source do
        state =
          case Scenic.PubSub.get(state.source) do
            nil ->
              state

            buf_state ->
              cursor =
                case buf_state.cursor do
                  %{line: l, col: c} -> {l, c}
                  _ -> {1, 1}
                end

              # Convert selection from buffer format %{start: ..., end: ...} to TextField format {start, end}
              selection =
                case buf_state.selection do
                  %{start: start_pos, end: end_pos} -> {start_pos, end_pos}
                  nil -> nil
                  # Pass through if already in tuple format
                  other -> other
                end

              %{
                state
                | lines: buf_state.data,
                  cursor: cursor,
                  selection: selection,
                  # In store_backed mode, we don't need local undo stacks
                  undo_stack: [],
                  redo_stack: []
              }
          end

        Scenic.PubSub.subscribe(state.source)
        state
      else
        state
      end

    # Build the expensive folded/wrapped projection once. Wheel events reuse
    # it; document or layout changes invalidate it through its cache key.
    state =
      state
      |> hydrate_decorations(data)
      |> hydrate_annotations()
      |> hydrate_buttons()
      |> Renderer.prepare_display_cache()

    # A field created with its caret placed (a find bar re-created after a
    # zoom, its caret after the query) shows that caret: a long query was
    # drawn from its start, the caret out of sight past the end (QA B-144).
    state =
      if state.input_mode == :direct and Map.has_key?(data, :initial_cursor),
        do: State.ensure_cursor_visible(state),
        else: state

    # Render initial graph
    graph = Renderer.initial_render(Graph.build(), state)

    # Start cursor blink timer (only if editable)
    {:ok, timer} =
      if state.editable do
        :timer.send_interval(state.cursor_blink_rate, :blink)
      else
        {:ok, nil}
      end

    # Update state with timer reference
    state = %{state | cursor_timer: timer}

    # An optional second store: token spans for the document being shown.
    # Retained values arrive on subscribe like any other source.
    if state.highlight_source, do: Scenic.PubSub.subscribe(state.highlight_source)
    if state.decoration_source, do: Scenic.PubSub.subscribe(state.decoration_source)
    if state.annotation_source, do: Scenic.PubSub.subscribe(state.annotation_source)
    if state.button_source, do: Scenic.PubSub.subscribe(state.button_source)

    # Request input for direct mode or store_backed mode
    # Only request keyboard input if editable - otherwise just register for mouse/scroll
    # This prevents read-only TextFields from stealing keyboard input
    if state.input_mode in [:direct, :store_backed] do
      if state.editable do
        # Full input for editable fields
        request_input(scene, [:cursor_button, :cursor_pos, :key, :codepoint, :cursor_scroll])
      else
        # Only mouse/scroll for read-only fields (allows clicking, scrolling, but no typing)
        request_input(scene, [:cursor_button, :cursor_pos, :cursor_scroll])
      end
    end

    scene =
      scene
      |> assign(state: state, graph: graph)
      |> push_graph(graph)

    # Printable text is a separate Scenic input class from :key. Capturing
    # only :codepoint lets global shortcuts continue to reach RootScene while
    # guaranteeing that exactly the most recently focused TextField receives
    # typed characters. Scenic keeps captures as a stack, so releasing on blur
    # naturally restores the previous field.
    if state.focused, do: capture_typing(scene, state)

    # Note: We don't use capture_input here because it steals input globally,
    # preventing shortcuts like space+k from reaching RootScene.
    # request_input (called above) is sufficient for normal TextField operation.

    {:ok, scene}
  end

  # Decorations already published are there in the first frame, and the view
  # opens on the line it was asked to with their filler counted.
  defp hydrate_decorations(%State{decoration_source: nil} = state, _data), do: state

  defp hydrate_decorations(%State{} = state, data) do
    case Scenic.PubSub.fetch(state.decoration_source) do
      {:ok, payload} ->
        state |> Reducer.put_decorations(payload) |> scroll_to_first_visible_line(data)

      {:error, :not_found} ->
        state
    end
  end

  defp hydrate_annotations(%State{annotation_source: nil} = state), do: state

  defp hydrate_annotations(%State{} = state) do
    case Scenic.PubSub.fetch(state.annotation_source) do
      {:ok, payload} -> Reducer.put_annotations(state, payload)
      {:error, :not_found} -> state
    end
  end

  defp hydrate_buttons(%State{button_source: nil} = state), do: state

  defp hydrate_buttons(%State{} = state) do
    case Scenic.PubSub.fetch(state.button_source) do
      {:ok, payload} -> %{state | buttons: payload}
      {:error, :not_found} -> state
    end
  end

  defp scroll_to_first_visible_line(%State{} = state, %{first_visible_line: line})
       when is_integer(line) do
    {row, _col} = Renderer.source_to_display_cursor(state, {line, 1})
    scroll = %{state.scroll | offset_y: (row - 1) * State.line_height(state)}
    %{state | scroll: Widgex.Scroll.ScrollState.clamp(scroll)}
  end

  defp scroll_to_first_visible_line(state, _data), do: state

  # ===== INPUT HANDLING (Phase 2) =====

  def handle_input(input, _context, scene) do
    scene = input |> hover_annotations(scene) |> then(&hover_buttons(input, &1))
    state = scene.assigns.state

    # On a Mac the command key arrives as :meta. Rewriting it here, at the one
    # door input comes through, means every clause below can say [:ctrl] and be
    # right on both platforms — rather than every clause having to say "or the
    # other one" and one of them eventually forgetting to. Keypad Enter is
    # renamed to Enter at the same door, for the same reason.
    input = input |> normalize_key() |> normalize_modifiers()

    # CRITICAL: Only process keyboard input if focused AND editable
    # This prevents unfocused/read-only TextFields from stealing input
    # (e.g., buffer pane shouldn't receive input when search bar is open,
    #  read-only HyperCards shouldn't capture keyboard input)
    case input do
      # Every field hears of every press, whatever was drawn over it there.
      {:cursor_button, {_button, 1, _mods, at}} ->
        if Enum.any?(state.covers, &in_rect?(&1, at)),
          do: {:noreply, scene},
          else: press(input, at, scene)

      # The host acts on these; it asked for the keyboard too.
      {:key, {key, _action, mods}} when state.host_keys != [] ->
        if {key, Enum.sort(mods)} in state.host_keys,
          do: {:noreply, scene},
          else: take_input(input, scene)

      _input ->
        take_input(input, scene)
    end
  end

  # What a button, a note or a collapsed row stands for is the host's to show. A press
  # on it is that and nothing else: the caret and the keyboard stay where they are.
  defp press(input, coords, scene) do
    state = scene.assigns.state

    case input do
      {:cursor_button, {:btn_left, 1, _mods, _at}} when is_nil(state.gutter_menu) ->
        cond do
          button = button_at(state, coords) ->
            {action, key} = button
            send_parent_event(scene, {:row_button, state.id, action, key})
            {:noreply, scene}

          line = annotated_line_at(state, coords) ->
            send_parent_event(scene, {:annotation_clicked, state.id, line})
            {:noreply, scene}

          line = Reducer.collapsed_line_at(state, coords) ->
            send_parent_event(scene, {:collapsed_clicked, state.id, line})
            {:noreply, scene}

          true ->
            take_input(input, scene)
        end

      _input ->
        take_input(input, scene)
    end
  end

  defp button_at(state, at),
    do: if(not point_in_overlay?(state, at), do: RowButtons.at(state, at))

  defp hover_buttons({:cursor_pos, at}, %{assigns: %{state: %{buttons: %{}}}} = scene) do
    state = scene.assigns.state
    busy? = state.text_drag == true or not is_nil(state.scrollbar_drag)
    button = if not busy?, do: button_at(state, at)

    if button == state.button_hover,
      do: scene,
      else: redraw(scene, state, %{state | button_hover: button})
  end

  defp hover_buttons(_input, scene), do: scene

  # The line whose note is at a point of the column, or nil elsewhere.
  defp annotated_line_at(state, {x, y}) do
    if x >= 0 and x < State.annotation_width(state) and y >= 0 and
         y <= state.frame.size.height and not point_in_overlay?(state, {x, y}) do
      row =
        max(
          1,
          div(
            max(trunc(y + state.scroll.offset_y - Renderer.rows_top()), 0),
            State.line_height(state)
          ) + 1
        )

      if row <= Renderer.display_row_count(state) and
           Renderer.row_kind(state, row) not in [:filler, :collapsed],
         do: Renderer.display_to_source_line(state, row)
    end
  end

  # How long the pointer rests on a note before more is said, which lies over the
  # text: passing by must not show it.
  @annotation_rest_ms 350

  # Looked at before the input goes where it goes, and never in its way.
  defp hover_annotations({:cursor_pos, at}, %{assigns: %{state: %{annotations: %{}}}} = scene) do
    state = scene.assigns.state
    busy? = state.text_drag == true or not is_nil(state.scrollbar_drag)
    line = if not busy?, do: annotated_line_at(state, at)
    key = line && Annotations.at(state.annotations, line)

    if key == state.annotation_hover do
      scene
    else
      if key != nil,
        do: Process.send_after(self(), {:annotation_rested, key, line}, @annotation_rest_ms)

      redraw(scene, state, %{state | annotation_hover: key, annotation_tip: nil})
    end
  end

  # The text moves from under the pointer, or is about to.
  defp hover_annotations(input, %{assigns: %{state: %{annotation_hover: key}}} = scene)
       when key != nil and elem(input, 0) in [:cursor_scroll, :key, :codepoint, :cursor_button] do
    state = scene.assigns.state
    redraw(scene, state, Reducer.drop_annotation_hover(state))
  end

  defp hover_annotations(_input, scene), do: scene

  defp redraw(scene, state, new_state) do
    graph = Renderer.update_render(scene.assigns.graph, state, new_state)
    scene |> assign(state: new_state, graph: graph) |> push_graph(graph)
  end

  defp take_input(input, scene) do
    state = scene.assigns.state

    case input do
      # The y bound too: a right-click on a tab above the gutter opened this
      # menu half under the tab bar, and it ate the next click (QA B-083).
      {:cursor_button, {:btn_right, 1, _mods, {x, y}}}
      when state.show_line_numbers == true and state.folding and x >= 0 and
             x <= state.line_number_width and
             y >= 0 and y <= state.frame.size.height ->
        update_scene(scene, state, %{
          state
          | gutter_menu: %{
              x: x,
              y: y,
              hovered: nil,
              hovered_option: nil,
              select_expanded?: false
            }
        })

      {:cursor_pos, coords} when not is_nil(state.gutter_menu) ->
        bounds = Renderer.gutter_menu_bounds(state)

        {hovered, hovered_option} =
          case ScenicWidgets.Menu.Dropdown.row_at(bounds, coords) do
            {:gutter_fold_level, {_x, local_y}} ->
              row_height = Renderer.gutter_menu_theme(state).dropdown_item_height

              option =
                if state.gutter_menu.select_expanded? and local_y >= row_height,
                  do: floor(local_y / row_height),
                  else: nil

              {:gutter_fold_level, if(option in 1..5, do: option)}

            {id, _local} ->
              {id, nil}

            _ ->
              {nil, nil}
          end

        if {hovered, hovered_option} ==
             {Map.get(state.gutter_menu, :hovered), Map.get(state.gutter_menu, :hovered_option)} do
          {:noreply, scene}
        else
          update_scene(scene, state, %{
            state
            | gutter_menu: %{
                state.gutter_menu
                | hovered: hovered,
                  hovered_option: hovered_option
              }
          })
        end

      {:cursor_button, {:btn_left, 1, _mods, coords}} when not is_nil(state.gutter_menu) ->
        handle_gutter_menu_click(scene, state, coords)

      {:key, {:key_esc, 1, _mods}} when not is_nil(state.gutter_menu) ->
        update_scene(scene, state, %{state | gutter_menu: nil})

      # Not during a drag: the fold hover keeps the pointer moves it takes,
      # so a drag-select into the gutter stopped following the pointer beside
      # any foldable line (QA B-087).
      {:cursor_pos, {x, y}}
      when state.show_line_numbers == true and state.folding and state.text_drag != true and
             is_nil(state.scrollbar_drag) ->
        handle_fold_hover(input, scene, state, x, y)

      {:cursor_button, {:btn_left, 1, _mods, {x, y}}}
      when state.show_line_numbers == true and state.folding ->
        # Scenic has already transformed pointer coordinates into the
        # component's local space. Subtracting frame.pin here made gutter
        # controls work only when the TextField happened to sit at {0, 0}.
        # The y bound too: a click on the first tab's left edge folded the
        # document's top line (QA B-084).
        if x <= state.line_number_width and point_in_frame?(state.frame, x, y) do
          local_y = y + state.scroll.offset_y
          display_line = max(1, div(max(trunc(local_y), 0), State.line_height(state)) + 1)
          source_line = Renderer.display_to_source_line(state, display_line)

          # The gutter beside a filler row belongs to no line.
          result =
            if Renderer.row_kind(state, display_line) == :filler,
              do: {:noop, state},
              else: Reducer.process_action(state, {:toggle_fold, source_line})

          case result do
            {:event, event, new_state} ->
              send_parent_event(scene, event)
              new_state = Reducer.update_scroll_content_size(new_state)
              maybe_persist_view(state, new_state)
              update_scene(scene, state, move_caret_out_of_folds(new_state))

            {:noop, _} ->
              {:noreply, scene}
          end
        else
          do_handle_input(input, scene)
        end

      # An overlay owns the keyboard — ignore ALL key input regardless of our
      # own focus flag. This is a second, independent guard: focus is granted
      # and revoked by asynchronous messages, so during the window in which an
      # overlay is opening, a still-focused editor would otherwise apply the
      # user's keystrokes to the DOCUMENT. That is how typing a search query
      # (and the backspaces clearing it) silently edited the open file.
      {:key, _} when state.overlay_open != false and state.overlay_open != nil ->
        {:noreply, scene}

      {:codepoint, _} when state.overlay_open != false and state.overlay_open != nil ->
        {:noreply, scene}

      # Keyboard input - only process if focused AND editable. But the wheel turns
      # whatever is under the pointer, and says nothing of Shift: that much of the
      # keyboard is every field's to hear.
      {:key, key} when not state.focused or not state.editable ->
        {:noreply, assign(scene, state: State.hear_shift(state, key))}

      {:codepoint, _} when not state.focused or not state.editable ->
        {:noreply, scene}

      # Scroll is positional: only act on it when the pointer is inside this
      # component's frame. request_input delivers every scroll event globally,
      # so without this bound-check two components on screen (e.g. an editor
      # beside a sidebar) would BOTH scroll on a single wheel event.
      {:cursor_scroll, {{_dx, _dy}, {x, y}}} ->
        if point_in_frame?(state.frame, x, y) and not point_in_overlay?(state, {x, y}) do
          {:cursor_scroll, {_delta, position}} = input = coalesce_scroll_input(input, state.frame)
          input |> do_handle_input(scene) |> drag_follows_scroll(position)
        else
          {:noreply, scene}
        end

      {:cursor_scroll, {_dx, _dy, x, y}} ->
        if point_in_frame?(state.frame, x, y) and not point_in_overlay?(state, {x, y}) do
          input |> do_handle_input(scene) |> drag_follows_scroll({x, y})
        else
          {:noreply, scene}
        end

      {:cursor_pos, position} when not is_nil(state.scrollbar_drag) ->
        do_handle_input({:cursor_pos, newest_drag_position(position)}, scene)

      # A drag held still past the view's edge keeps scrolling (QA B-115).
      # The drag clause maps the pointer through the CURRENT scroll, so the
      # same position replayed after a scroll lands further on: a tick that
      # replays it is the autoscroll. The selection's end follows only the
      # newest pointer position, so queued moves are drained as for a thumb
      # drag: in a 100,000-line file each took ~90 ms, and a one-second drag
      # went on selecting for five seconds after the release (QA B-351).
      {:cursor_pos, pointer} when state.text_drag == true ->
        {x, y} = position = newest_drag_position(pointer)
        input = {:cursor_pos, position}
        outside? = past_text_edge?(state, x, y)

        if outside? and state.drag_autoscroll != true,
          do: Process.send_after(self(), :drag_autoscroll, @drag_autoscroll_ms)

        state = %{
          state
          | drag_pointer: position,
            drag_autoscroll: state.drag_autoscroll == true or outside?
        }

        do_handle_input(input, assign(scene, state: state))

      # Mouse input - always process (for clicks)
      # But don't allow gaining focus if not editable
      _ ->
        do_handle_input(input, scene)
    end
  end

  # The wheel moves the text under a still pointer, and a drag-select's end is
  # mapped from a pointer move: replay the pointer so the selection follows the
  # scroll, as it would a move (QA B-315).
  defp drag_follows_scroll({:noreply, scene}, position) do
    if scene.assigns.state.text_drag == true,
      do: do_handle_input({:cursor_pos, position}, scene),
      else: {:noreply, scene}
  end

  # A thumb drag sets the offset from where the drag started, so only the
  # pointer's newest position matters. In a 100,000-line file each step took
  # ~0.3 s to draw, and a half-second drag arrived four seconds late (QA
  # B-120). Only the moves queued AHEAD of any other message are skipped: a
  # move made after the button came up must not reach the drag.
  defp newest_drag_position(position) do
    {:messages, queued} = Process.info(self(), :messages)

    queued
    |> Enum.take_while(&match?({:_input, {:cursor_pos, _}, _raw, _id}, &1))
    |> length()
    |> take_drag_positions(position)
  end

  defp take_drag_positions(0, position), do: position

  defp take_drag_positions(count, _position) do
    receive do
      {:_input, {:cursor_pos, newer}, _raw, _id} -> take_drag_positions(count - 1, newer)
    end
  end

  defp point_in_overlay?(%State{overlay_open: %{} = rect}, at), do: in_rect?(rect, at)

  defp point_in_overlay?(%State{overlay_open: true}, _coords), do: true
  defp point_in_overlay?(_state, _coords), do: false

  defp in_rect?(%{x: x0, y: y0, width: w, height: h}, {x, y}),
    do: x >= x0 and x <= x0 + w and y >= y0 and y <= y0 + h

  # Scenic's requested positional input is transformed into this child scene's
  # local coordinate space. frame.pin belongs to the parent layout and must not
  # be subtracted or included here.
  defp point_in_frame?(%{size: %{width: w, height: h}}, x, y) do
    x >= 0 and x <= w and y >= 0 and y <= h
  end

  # Past the view's edge, for a held drag: outside the frame, or left of the
  # text (the gutter). With no pane beside it the frame's left edge is the
  # window's, so the pointer can't get further left (QA B-164).
  defp past_text_edge?(state, x, y) do
    not point_in_frame?(state.frame, x, y) or x < State.text_x_offset(state)
  end

  # Scenic delivers requested input as ordinary process messages. A high-rate
  # wheel can therefore enqueue hundreds of frames while this component is
  # rendering the first few. Collapse a bounded burst into one accumulated
  # movement. Selective receive intentionally leaves non-scroll messages (for
  # example a buffer-store snapshot) at the front of the queue, giving control
  # changes a chance to pre-empt the remaining wheel backlog.
  defp coalesce_scroll_input({:cursor_scroll, {{dx, dy}, position}}, frame) do
    {dx, dy, position} = drain_scroll_inputs(dx, dy, position, frame, 128)
    {:cursor_scroll, {{dx, dy}, position}}
  end

  defp drain_scroll_inputs(dx, dy, position, _frame, 0), do: {dx, dy, position}

  defp drain_scroll_inputs(dx, dy, position, frame, remaining) do
    receive do
      {:_input, {:cursor_scroll, {{next_dx, next_dy}, {x, y} = next_position}}, _raw, _id} ->
        if point_in_frame?(frame, x, y) do
          drain_scroll_inputs(
            dx + next_dx,
            dy + next_dy,
            next_position,
            frame,
            remaining - 1
          )
        else
          drain_scroll_inputs(dx, dy, position, frame, remaining - 1)
        end
    after
      0 -> {dx, dy, position}
    end
  end

  # The driver names the keypad's Enter :key_kpenter and sends no codepoint
  # with it; to a person it is Enter.
  defp normalize_key({:key, {:key_kpenter, action, mods}}),
    do: {:key, {:key_enter, action, mods}}

  defp normalize_key(input), do: input

  defp normalize_modifiers({:key, {key, action, mods}}),
    do: {:key, {key, action, ScenicWidgets.PrimaryModifier.normalize(mods)}}

  defp normalize_modifiers(input), do: input

  defp do_handle_input(input, scene) do
    state = scene.assigns.state

    # For store_backed mode, translate input to actions and dispatch to the store
    if state.input_mode == :store_backed do
      handle_store_backed_input(input, scene)
    else
      # Original direct mode handling
      handle_direct_mode_input(input, scene)
    end
  end

  # Handle input for store_backed mode - dispatch semantic actions to the store
  defp handle_store_backed_input(input, scene) do
    state = scene.assigns.state

    action = Reducer.input_to_buffer_action(state, input)

    if state.read_only and not Reducer.read_only_allows?(action),
      do: refuse_edit(action, scene),
      else: perform_store_backed_action(action, scene)
  end

  # The one place a read-only field turns input away: the host may want to say
  # why nothing happened, or do what was asked to something else.
  defp refuse_edit(action, scene) do
    send_parent_event(scene, {:read_only_edit_attempt, scene.assigns.state.id, action})
    {:noreply, scene}
  end

  defp perform_store_backed_action(action, scene) do
    state = scene.assigns.state

    case action do
      nil ->
        # No action to send (e.g., unhandled key)
        {:noreply, scene}

      {:clipboard_copy, _text} ->
        if state.dispatch, do: GenServer.cast(state.dispatch, {:action, [{:copy, :selection}]})
        {:noreply, scene}

      {:clipboard_cut, _text} ->
        if state.dispatch, do: GenServer.cast(state.dispatch, {:action, [{:cut, :selection}]})
        {:noreply, scene}

      {:clipboard_paste} ->
        if state.dispatch, do: GenServer.cast(state.dispatch, {:action, [{:paste, :at_cursor}]})
        {:noreply, scene}

      {:local_update, new_state} ->
        # Some updates (like focus, scrollbar drag) are handled locally
        maybe_persist_view(state, new_state)
        update_scene(scene, state, new_state)

      {:click_move_cursor, new_state, action} ->
        # Click updates focus locally and sends cursor move to buffer
        if state.dispatch do
          GenServer.cast(state.dispatch, {:action, [action]})
        end

        announce_focus_taken(scene, state, new_state)
        update_scene(scene, state, new_state)

      {:drag_select, new_state, action} ->
        # Drag selection updates cursor locally and sends selection to buffer
        if state.dispatch do
          GenServer.cast(state.dispatch, {:action, [action]})
        end

        update_scene(scene, state, new_state)

      {:double_click_select, new_state, action} ->
        # Double-click word selection - send selection action to buffer
        if state.dispatch do
          GenServer.cast(state.dispatch, {:action, [action]})
        end

        announce_focus_taken(scene, state, new_state)
        update_scene(scene, state, new_state)

      {:find_requested, id} ->
        # Emit find_requested event to parent scene
        send_parent_event(scene, {:find_requested, id})
        {:noreply, scene}

      {:replace_mode_requested, id} ->
        # Emit replace_mode_requested event to parent scene (Ctrl+H)
        send_parent_event(scene, {:replace_mode_requested, id})
        {:noreply, scene}

      # A vertical move the widget resolved itself, because word wrap (or a
      # fold) made "the line above" a view question. The goal column is kept
      # here — the store has no notion of one — and the store is handed an
      # absolute position.
      {:display_move, goal, buffer_action} ->
        if state.dispatch, do: GenServer.cast(state.dispatch, {:action, [buffer_action]})

        update_scene(scene, state, Reducer.begin_display_move(state, goal))

      {:goto_line_requested, id} ->
        # Emit goto_line_requested event to parent scene (Ctrl+G)
        send_parent_event(scene, {:goto_line_requested, id})
        {:noreply, scene}

      :save ->
        # Emit save_requested event to parent scene
        send_parent_event(scene, {:save_requested, state.id, State.get_text(state)})
        {:noreply, scene}

      action when is_tuple(action) or is_atom(action) ->
        # Send action to buffer controller
        if state.dispatch do
          GenServer.cast(state.dispatch, {:action, [action]})
        end

        # Wait for buffer broadcast to update
        {:noreply, assign(scene, state: mark_caret_motion(state, action))}
    end
  end

  # Handle input for direct mode (original implementation)
  defp handle_direct_mode_input(input, scene) do
    state = scene.assigns.state

    result = Reducer.process_input(state, input)

    if state.read_only and not Reducer.read_only_allows?(state, result),
      do: refuse_edit(refused(result), scene),
      else: take_direct_result(result, scene)
  end

  defp refused({:event, event, _new_state}), do: event
  defp refused({:noop, _new_state}), do: :edit

  defp take_direct_result(result, scene) do
    state = scene.assigns.state

    case result do
      {:noop, ^state} ->
        {:noreply, scene}

      {:noop, new_state} ->
        update_scene(scene, state, new_state)

      {:event, {:clipboard_copy, _id, text}, new_state} ->
        case clipboard_copy(text) do
          :ok ->
            send_parent_event(scene, {:clipboard_copy, state.id, text})
            update_scene(scene, state, new_state)

          {:error, reason} ->
            clipboard_error(scene, :copy, reason)
        end

      # A cut is an edit too: a parent that follows the field through
      # :text_changed (the find bar's search, the Save As name) kept the text
      # from before the cut (QA B-159).
      {:event, {:clipboard_cut, _id, text}, new_state} ->
        case clipboard_copy(text) do
          :ok ->
            send_parent_event(scene, {:clipboard_cut, state.id, text})
            send_parent_event(scene, {:text_changed, state.id, State.get_text(new_state)})
            update_scene(scene, state, new_state)

          {:error, reason} ->
            clipboard_error(scene, :cut, reason)
        end

      {:event, {:clipboard_paste_requested, _id}, new_state} ->
        case clipboard_paste() do
          {:ok, clipboard_text} ->
            {:event, event_data, final_state} =
              Reducer.process_action(new_state, {:insert_text, clipboard_text})

            send_parent_event(scene, event_data)
            update_scene(scene, state, final_state)

          {:error, reason} ->
            clipboard_error(scene, :paste, reason)
        end

      {:event, event_data, new_state} ->
        send_parent_event(scene, event_data)
        update_scene(scene, state, new_state)
    end
  end

  # ===== EXTERNAL CONTROL (Phase 3) =====

  @doc """
  Handle action messages from parent scene.
  Actions are processed by the Reducer and may emit events.
  In store_backed mode, actions are forwarded to the store.
  """
  def handle_put({:action, action}, scene) do
    state = scene.assigns.state
    action = host_fold_target(state, action)

    if fold_action?(action) do
      case Reducer.process_action(state, action) do
        {:noop, new_state} ->
          update_scene(scene, state, new_state)

        {:event, event_data, new_state} ->
          send_parent_event(scene, event_data)
          maybe_persist_view(state, new_state)
          new_state = move_caret_out_of_folds(new_state)
          update_scene(scene, state, Reducer.update_scroll_content_size(new_state))
      end
    else
      if state.input_mode == :store_backed and state.dispatch do
        # Forward action to the store - the published snapshot updates us
        GenServer.cast(state.dispatch, {:action, [action]})
        {:noreply, assign(scene, state: mark_caret_motion(state, action))}
      else
        # Direct mode - process locally
        case Reducer.process_action(state, action) do
          {:noop, new_state} ->
            update_scene(scene, state, new_state)

          {:event, event_data, new_state} ->
            send_parent_event(scene, event_data)
            update_scene(scene, state, new_state)
        end
      end
    end
  end

  # The caret to a line, and that line to the middle of the view, for a jump:
  # what is around the place is wanted too. Store-backed, the view waits for
  # the store to say that the caret is there.
  def handle_put({:go_to, {line, col} = cursor}, scene)
      when is_integer(line) and is_integer(col) do
    state = scene.assigns.state

    if state.input_mode == :store_backed do
      GenServer.cast(state.dispatch, {:action, [{:set_cursor, cursor}]})

      {:noreply,
       assign(scene, state: %{state | reveal_caret_on_next_snapshot: {:center, cursor}})}
    else
      update_scene(scene, state, State.center_cursor(%{state | cursor: cursor, selection: nil}))
    end
  end

  # A caret motion forwarded to the store: its answer must show the caret even
  # when the caret did not move (Ctrl+End at the end, Right at the end of the
  # file, after the view was wheel-scrolled away). Sublime shows the caret on
  # every motion command. QA B-126.
  defp mark_caret_motion(state, action) do
    if caret_motion?(action), do: %{state | reveal_caret_on_next_snapshot: true}, else: state
  end

  defp caret_motion?(action) when is_tuple(action),
    do: elem(action, 0) in [:move_cursor, :select_to, :select_text]

  defp caret_motion?(_action), do: false

  # The host's Toggle Fold names the caret's line: from a block's body it
  # folds that block, as the command says (QA B-191). Gutter clicks name an
  # exact row and go to the Reducer directly.
  defp host_fold_target(state, {:toggle_fold, line}) when is_integer(line),
    do:
      {:toggle_fold,
       ScenicWidgets.TextField.Folding.enclosing_header(state.lines, state.folds, line)}

  defp host_fold_target(_state, action), do: action

  defp fold_action?({:toggle_fold, line}) when is_integer(line), do: true
  defp fold_action?({:fold_to_level, level}) when level in 1..5, do: true
  defp fold_action?(:unfold_all), do: true
  defp fold_action?(_), do: false

  defp handle_gutter_menu_click(scene, state, coords) do
    bounds = Renderer.gutter_menu_bounds(state)

    case ScenicWidgets.Menu.Dropdown.row_at(bounds, coords) do
      {:gutter_fold_level, {_x, local_y}} ->
        row_height = Renderer.gutter_menu_theme(state).dropdown_item_height
        option = floor(local_y / row_height)

        if state.gutter_menu.select_expanded? and option in 1..5 do
          apply_gutter_fold_action(scene, state, {:fold_to_level, option})
        else
          menu = %{state.gutter_menu | select_expanded?: not state.gutter_menu.select_expanded?}
          update_scene(scene, state, %{state | gutter_menu: menu})
        end

      {:gutter_clear_folds, _local} ->
        apply_gutter_fold_action(scene, state, :unfold_all)

      _outside_or_panel ->
        update_scene(scene, state, %{state | gutter_menu: nil})
    end
  end

  defp apply_gutter_fold_action(scene, state, action) do
    case action do
      {:fold_to_level, level} -> send_parent_event(scene, {:fold_level_changed, state.id, level})
      _ -> :ok
    end

    case Reducer.process_action(%{state | gutter_menu: nil}, action) do
      {:noop, new_state} ->
        update_scene(scene, state, new_state)

      {:event, event, new_state} ->
        send_parent_event(scene, event)
        maybe_persist_view(state, new_state)
        new_state = move_caret_out_of_folds(new_state)
        update_scene(scene, state, Reducer.update_scroll_content_size(new_state))
    end
  end

  # A fold that hides the caret's line moves the caret to the end of the
  # fold's header, as Sublime does: left inside, it was drawn on line 1 and
  # Down moved it from the hidden line, up into another block (QA B-189).
  # Store-backed, the store owns the caret: the move goes after the folds
  # (maybe_persist_view) to the same process, so it sees them first.
  defp move_caret_out_of_folds(state) do
    {line, _col} = state.cursor

    case ScenicWidgets.TextField.Folding.hiding_header(state.lines, state.folds, line) do
      nil ->
        state

      header ->
        cursor = {header, String.length(Enum.at(state.lines, header - 1)) + 1}

        if state.input_mode == :store_backed and state.dispatch do
          GenServer.cast(state.dispatch, {:action, [{:set_cursor, cursor}]})
          state
        else
          %{state | cursor: cursor, selection: nil}
        end
    end
  end

  defp handle_fold_hover(input, scene, state, x, y) do
    hover_line =
      if x <= state.line_number_width and point_in_frame?(state.frame, x, y) do
        local_y = y + state.scroll.offset_y
        display_line = max(1, div(max(trunc(local_y), 0), State.line_height(state)) + 1)
        source_line = Renderer.display_to_source_line(state, display_line)

        if Renderer.row_kind(state, display_line) != :filler and
             ScenicWidgets.TextField.Folding.foldable?(state.lines, source_line),
           do: source_line
      end

    if hover_line == state.fold_hover_line do
      if is_nil(hover_line), do: do_handle_input(input, scene), else: {:noreply, scene}
    else
      new_state = %{state | fold_hover_line: hover_line}
      graph = Renderer.update_render(scene.assigns.graph, state, new_state)
      new_scene = scene |> assign(state: new_state, graph: graph) |> push_graph(graph)
      if is_nil(hover_line), do: do_handle_input(input, new_scene), else: {:noreply, new_scene}
    end
  end

  # Seed the field with text and show it SELECTED, so the next character typed
  # replaces it. A field seeded with a guess — the word under the cursor, the
  # last thing searched for — otherwise makes you notice the guess and delete
  # it before you can type what you actually wanted.
  def handle_put({:seed_text, text}, scene) when is_bitstring(text) do
    state = %{
      scene.assigns.state
      | lines: [text],
        cursor: {1, String.length(text) + 1},
        selection: selection_over(text)
    }

    send_parent_event(scene, {:text_changed, scene.assigns.state.id, text})
    update_scene(scene, scene.assigns.state, state)
  end

  defp selection_over(""), do: nil
  defp selection_over(text), do: {{1, 1}, {1, String.length(text) + 1}}

  def handle_put(text, scene) when is_bitstring(text) do
    # Text replacement - also move cursor to end of text
    lines = State.text_lines(scene.assigns.state.mode, text)
    last_line = length(lines)
    last_col = String.length(List.last(lines) || "") + 1

    state = %{
      scene.assigns.state
      | lines: lines,
        # Move cursor to end
        cursor: {last_line, last_col}
    }

    send_parent_event(scene, {:text_changed, scene.assigns.state.id, text})
    update_scene(scene, scene.assigns.state, state)
  end

  # A click focuses this field on the spot, because waiting for a round trip to
  # the host before the caret appears feels broken. But the host is the only
  # thing that knows what ELSE holds the keyboard — a sibling pane, a sidebar —
  # and clicks never reach it: they are positional, and they land here.
  #
  # So say so. A host that ignores the event keeps the old behaviour; a host
  # that handles it can blur whatever was focused before. Without this, two
  # panes can hold the keyboard at once and every keystroke is typed twice —
  # once into the document, once into a search field.
  defp announce_focus_taken(scene, %State{focused: false}, %State{focused: true} = new_state) do
    capture_typing(scene, new_state)
    send_parent_event(scene, {:focus_taken, new_state.id})
  end

  defp announce_focus_taken(_scene, _old_state, _new_state), do: :ok

  # In external mode the host hands this field its input (`{:user_input, input}`
  # casts); taking the characters as well would deliver them out of order.
  defp capture_typing(_scene, %State{input_mode: :external}), do: :ok
  defp capture_typing(_scene, %State{editable: false}), do: :ok
  defp capture_typing(scene, %State{}), do: capture_input(scene, :codepoint)

  def handle_put(:focus, scene) do
    # Focus the text field
    state = State.focus(scene.assigns.state)
    capture_typing(scene, state)
    update_scene(scene, scene.assigns.state, state)
  end

  def handle_put(:blur, scene) do
    # Blur the text field
    state = State.blur(scene.assigns.state)
    if state.editable and state.input_mode != :external, do: release_input(scene, :codepoint)
    update_scene(scene, scene.assigns.state, state)
  end

  @doc """
  Apply editor settings (and/or a new frame) IN PLACE.

  Rebuilds this component's graph from scratch while keeping the process
  alive — so its input registration, focus and cursor survive. Hosts should
  prefer this over delete-and-recreate: during a recreation there is a
  window in which the old component has died and the new one has not yet
  requested input, and any keystroke or click arriving in that window is
  lost. (Symptom: a character vanishes if you type while toggling a setting.)

  Recognised keys include line numbers, matching braces, current-line/current-column
  highlights, wrapping, tab width, frame, colors, font, `highlight_styles`,
  `decoration_styles`, `annotation_styles`, `scroll_link`, `read_only`, `folding` and `host_keys`. Unknown keys are ignored.
  """
  @doc """
  Set the "an overlay owns the pointer" flag.

  Deliberately does NOT re-render: the flag only gates click handling, and
  hosts toggle it on every menu open/close — including hover-switching
  between menus. Routing it through `{:update_settings, ...}` rebuilds the
  whole graph, which on a large document is slow enough to block the
  component and time out the caller.
  """
  def handle_put({:set_overlay_open, open?}, scene)
      when is_boolean(open?) or is_map(open?) or is_nil(open?) do
    {:noreply, assign(scene, state: State.set_overlay_open(scene.assigns.state, open?))}
  end

  # The host is putting the other half of a link level with this one, after a
  # change of document that neither reports: it asks where this one is.
  def handle_put(:report_scroll, scene) do
    state = %{scene.assigns.state | linked_scroll: nil}
    send_parent_event(scene, {:scrolled, state.id, State.link_offsets(state)})
    {:noreply, assign(scene, state: state)}
  end

  # Row decorations without a source: what `decoration_source` would publish.
  def handle_put({:set_decorations, payload}, scene), do: put_decorations(scene, payload)

  # Likewise annotations without a source.
  def handle_put({:set_annotations, payload}, scene), do: put_annotations(scene, payload)

  # The other half of a scroll link moved. Moves the view and tells nobody,
  # which is what keeps two linked fields from answering each other.
  def handle_put({:scroll_to, %{offset_x: _, offset_y: _} = offsets}, scene) do
    state = scene.assigns.state
    new_state = State.scroll_to(state, offsets)

    if new_state.scroll == state.scroll,
      do: {:noreply, assign(scene, state: new_state)},
      else: update_scene(scene, state, new_state, :link)
  end

  def handle_put({:update_settings, settings}, scene) when is_map(settings) do
    old_state = scene.assigns.state

    # A setting that reflows the text (word wrap, font, tab width, a new
    # frame) moves the caret's row. A caret the user could see must stay in
    # sight: turning wrap on added a row per long line above it and pushed it
    # below the view. A caret scrolled away on purpose stays away, and a
    # caret still on screen is left alone: hosts resend settings on renders
    # that change nothing, and those must not nudge the view.
    caret_was_on_screen? = State.cursor_on_screen?(old_state)

    new_state =
      Enum.reduce(
        [
          :show_line_numbers,
          :show_matching_brace,
          :highlight_current_line,
          :highlight_current_column,
          :wrap_mode,
          :auto_indent,
          :tab_width,
          :fold_level,
          :frame,
          :colors,
          :font,
          :overlay_open,
          :covers,
          :gutter_menu_theme,
          :highlight_styles,
          :decoration_styles,
          :annotation_styles,
          :button_styles,
          :scroll_link,
          :read_only,
          :host_keys,
          :placeholder
        ],
        old_state,
        fn
          key, acc ->
            case Map.fetch(settings, key) do
              {:ok, value} -> Map.put(acc, key, value)
              :error -> acc
            end
        end
      )

    # Recompute EVERY frame-derived value, in dependency order. Missing one
    # is subtle and severe: leaving the scroll's viewport dimensions stale
    # after a frame change made the content area compute an empty visible
    # region, so the gutter drew and the text did not.
    # A link that starts now has not asked for anything yet.
    new_state =
      if new_state.scroll_link != old_state.scroll_link,
        do: %{new_state | linked_scroll: nil},
        else: new_state

    new_state =
      new_state
      |> State.put_folding(Map.get(settings, :folding, new_state.folding))
      |> State.match_scroll_direction_to_wrap()
      |> State.recalculate_line_number_width()
      |> State.recalculate_scroll_viewport()
      |> Reducer.update_scroll_content_size()
      |> Renderer.prepare_display_cache()
      |> Reducer.keep_top_line(old_state)

    new_state =
      if caret_was_on_screen? and not State.cursor_on_screen?(new_state),
        do: new_state |> State.ensure_cursor_visible() |> Reducer.rest_on_anchor(),
        else: new_state

    new_state =
      new_state
      |> Map.put(:render_window, nil)
      |> State.advance_render_window()

    new_state = settle_link(scene, old_state, new_state, :layout)
    graph = Renderer.initial_render(Scenic.Graph.build(), new_state)

    scene =
      scene
      |> assign(state: new_state, graph: graph)
      |> push_graph(graph)

    {:noreply, scene}
  end

  def handle_put(%{editable: editable} = opts, scene) do
    # Update editable and optionally focused state
    state = scene.assigns.state

    # Handle cursor blink timer when editable changes
    new_timer =
      if editable != state.editable do
        if editable and state.cursor_timer == nil do
          # Becoming editable - start blink timer
          {:ok, timer} = :timer.send_interval(state.cursor_blink_rate, :blink)
          timer
        else
          if not editable and state.cursor_timer != nil do
            # Becoming read-only - stop blink timer
            :timer.cancel(state.cursor_timer)
            nil
          else
            state.cursor_timer
          end
        end
      else
        state.cursor_timer
      end

    # When entering edit mode, ensure cursor starts visible
    cursor_visible =
      if editable and not state.editable do
        # Always start with cursor visible when entering edit mode
        true
      else
        state.cursor_visible
      end

    new_state = %{
      state
      | editable: editable,
        focused: Map.get(opts, :focused, state.focused),
        cursor_timer: new_timer,
        cursor_visible: cursor_visible
    }

    # CRITICAL: When editable changes, update input registration
    # If becoming editable, request keyboard input; if becoming read-only, release it
    if editable != state.editable and state.input_mode in [:direct, :store_backed] do
      if editable do
        # Now editable - request keyboard input
        request_input(scene, [:cursor_button, :cursor_pos, :key, :codepoint, :cursor_scroll])
      else
        # Now read-only - only need mouse/scroll (release keyboard)
        # Note: Scenic doesn't have release_input, but re-requesting with fewer types works
        request_input(scene, [:cursor_button, :cursor_pos, :cursor_scroll])
      end
    end

    update_scene(scene, state, new_state)
  end

  # Still on the same note, and nothing has happened to it: more is said.
  def handle_info({:annotation_rested, key, line}, scene) do
    state = scene.assigns.state

    if state.annotation_hover == key and state.annotation_tip == nil and
         Annotations.at(state.annotations, line) == key,
       do: {:noreply, redraw(scene, state, %{state | annotation_tip: line})},
       else: {:noreply, scene}
  end

  # Released, or back inside the view: the tick stops (QA B-115).
  def handle_info(:drag_autoscroll, scene) do
    state = scene.assigns.state
    {x, y} = pointer = state.drag_pointer

    if state.text_drag == true and past_text_edge?(state, x, y) do
      Process.send_after(self(), :drag_autoscroll, @drag_autoscroll_ms)
      do_handle_input({:cursor_pos, pointer}, scene)
    else
      {:noreply, assign(scene, state: %{state | drag_autoscroll: false})}
    end
  end

  # ===== CURSOR BLINK TIMER =====

  @doc """
  Handle cursor blink timer message.
  """
  def handle_info(:blink, scene) do
    state = scene.assigns.state

    # Toggle cursor visibility
    new_state = %{state | cursor_visible: !state.cursor_visible}

    # Update only the cursor (efficient partial update)
    graph = Renderer.update_cursor_visibility(scene.assigns.graph, new_state)

    scene =
      scene
      |> assign(state: new_state, graph: graph)
      |> push_graph(graph)

    {:noreply, scene}
  end

  @doc """
  Handle buffer state snapshots pushed by the buffer's Scenic.PubSub source
  (store_backed mode). Delegates to the :buf_state_changes update path.
  """
  # Highlight-source snapshots: token spans for one document. Applied only
  # when they describe the document currently shown; the per-row text guard
  # in the renderer covers any lag between typing and re-lexing.
  def handle_info(
        {{Scenic.PubSub, :data}, {source, %{buffer_id: buffer_id, lines: lines}, _ts}},
        %{assigns: %{state: %State{highlight_source: source} = state}} = scene
      )
      when source != nil do
    if buffer_id == state.buffer_id and lines != state.highlights do
      update_scene(scene, state, %{state | highlights: lines})
    else
      {:noreply, scene}
    end
  end

  # Decoration-source snapshots: ScenicWidgets.TextField.Decorations, or nil.
  def handle_info(
        {{Scenic.PubSub, :data}, {source, payload, _ts}},
        %{assigns: %{state: %State{decoration_source: source}}} = scene
      )
      when source != nil,
      do: put_decorations(scene, payload)

  # Annotation-source snapshots: ScenicWidgets.TextField.Annotations, or nil.
  def handle_info(
        {{Scenic.PubSub, :data}, {source, payload, _ts}},
        %{assigns: %{state: %State{annotation_source: source}}} = scene
      )
      when source != nil,
      do: put_annotations(scene, payload)

  # What has buttons: ScenicWidgets.TextField.RowButtons, or nil. Something else may be
  # under the pointer now.
  def handle_info(
        {{Scenic.PubSub, :data}, {source, payload, _ts}},
        %{assigns: %{state: %State{button_source: source} = state}} = scene
      )
      when source != nil do
    if payload == state.buttons,
      do: {:noreply, scene},
      else: {:noreply, redraw(scene, state, %{state | buttons: payload, button_hover: nil})}
  end

  def handle_info({{Scenic.PubSub, :data}, {source, buf_state, _ts}}, scene) do
    if source == scene.assigns.state.source do
      handle_info({:buf_state_changes, newest_buf_state(source, buf_state)}, scene)
    else
      {:noreply, scene}
    end
  end

  # Each snapshot is the whole document. A big file takes the pane longer to
  # draw than the user takes to type the next key, so drawing every queued
  # snapshot in turn left the screen further behind with each key (QA B-113).
  # Only the newest describes what the user should see.
  defp newest_buf_state(source, buf_state) do
    receive do
      {{Scenic.PubSub, :data}, {^source, newer, _ts}} -> newest_buf_state(source, newer)
    after
      0 -> buf_state
    end
  end

  # Scenic.PubSub lifecycle notifications — deliberately specific clauses, a
  # catch-all on {{Scenic.PubSub, _}, _} would swallow :data updates.
  def handle_info({{Scenic.PubSub, :registered}, _}, scene), do: {:noreply, scene}
  def handle_info({{Scenic.PubSub, :unregistered}, _}, scene), do: {:noreply, scene}

  @doc """
  Handle buffer state updates (for store_backed mode).
  When the store publishes a new snapshot, update TextField to match.
  """
  def handle_info({:buf_state_changes, buf_state}, scene) do
    state = scene.assigns.state

    # Only process if we're in store_backed mode
    if state.input_mode == :store_backed do
      # Extract cursor from buffer state
      cursor =
        case buf_state.cursor do
          %{line: l, col: c} -> {l, c}
          _ -> state.cursor
        end

      # An answer to an earlier Up/Down of a fast run must not pull the caret
      # back behind the moves still on their way (QA B-184).
      {cursor, display_moves_in_flight} =
        Reducer.settle_display_moves(state.display_moves_in_flight, cursor)

      # Convert selection from buffer format %{start: ..., end: ...} to TextField format {{line, col}, {line, col}}.
      # Buffer mutators may store selection in two different map formats:
      #   - %{start: %{line: l, col: c}, end: ...}  (cursor struct format)
      #   - %{start: {l, c}, end: {l, c}}            (buffer_mutator.ex tuple format)
      # Both must be normalised to the {{line, col}, {line, col}} tuple that
      # get_selected_text/1 and delete_selection/1 expect.
      selection =
        case buf_state.selection do
          %{start: %{line: sl, col: sc}, end: %{line: el, col: ec}} ->
            {{sl, sc}, {el, ec}}

          %{start: {sl, sc}, end: {el, ec}} ->
            {{sl, sc}, {el, ec}}

          nil ->
            nil

          # Already in {{line, col}, {line, col}} tuple format
          other ->
            other
        end

      # Get new search state
      new_search_query = Map.get(buf_state, :search_query, state.search_query)
      new_search_matches = Map.get(buf_state, :search_matches, state.search_matches)
      new_search_index = Map.get(buf_state, :search_current_index, state.search_current_index)

      # Each snapshot brings its own copy of the lines. Equal text keeps the
      # copy already held: the display cache's key and every old-vs-new check
      # in the render compare lines, and two copies of a 100,000-line file
      # compare element by element (~1.4 ms) where one compares by pointer.
      # A drag held past the view's edge scrolled at half speed (QA B-352).
      lines_changed? = state.lines != buf_state.data
      lines = if lines_changed?, do: buf_state.data, else: state.lines

      # Update local state from buffer
      new_state = %{
        state
        | lines: lines,
          cursor: cursor,
          display_moves_in_flight: display_moves_in_flight,
          selection: selection,
          search_query: new_search_query,
          search_matches: new_search_matches,
          search_current_index: new_search_index
      }

      pane_view = Map.get(buf_state, :pane_view, %{})
      own_folds = State.own_folds(state)
      incoming_folds = Map.get(pane_view, :folds, MapSet.to_list(own_folds))
      incoming_uuid = Map.get(buf_state, :uuid)
      buffer_switched? = is_binary(incoming_uuid) and incoming_uuid != state.buffer_id

      # The store keeps folds by line number. An edit in this document that
      # adds or removes lines moves the folded blocks below it, so the folds
      # move with them, from this widget's own (newest) set (QA B-179).
      folds_follow_edit? =
        not buffer_switched? and own_folds != MapSet.new() and
          length(buf_state.data) != length(state.lines)

      new_folds =
        if folds_follow_edit?,
          do:
            ScenicWidgets.TextField.Folding.shift_after_edit(
              own_folds,
              state.lines,
              buf_state.data
            ),
          else: MapSet.new(incoming_folds)

      cursor_or_content_changed? = cursor != state.cursor or buf_state.data != state.lines

      # An edit or a jump that leaves the caret on a line a fold hides (Enter
      # at the end of a folded header puts the new line inside the fold) opens
      # that fold, as typing at a fold does in Sublime: the caret is never
      # hidden (QA B-185). Only on a change: a fold-to-level that covers a
      # resting caret stays folded until the caret moves.
      revealed_folds =
        if state.folding and cursor_or_content_changed? and not buffer_switched?,
          do:
            ScenicWidgets.TextField.Folding.expand_to_line(
              buf_state.data,
              new_folds,
              elem(cursor, 0)
            ),
          else: new_folds

      new_state =
        if state.folding,
          do: %{new_state | folds: revealed_folds},
          else: %{new_state | kept_folds: new_folds}

      # Decorations are kept by line number too. They move with an edit as the
      # folds do, until the host has computed them for the new text; another
      # document starts with none, or with ones that got here before it. A
      # field that learns the id of the document it already shows (its first
      # snapshot) has not switched.
      new_state =
        if buffer_switched? and state.buffer_id != nil do
          shown = %{new_state | buffer_id: incoming_uuid}
          Reducer.switch_annotations(state, Reducer.switch_decorations(state, shown))
        else
          Reducer.carry_annotations(state, Reducer.carry_decorations(state, new_state))
        end

      # Update scroll content size when lines change (critical for horizontal scrolling)
      # This ensures the scroll state knows the actual content dimensions
      new_state =
        if lines_changed? or new_state.decorations != state.decorations do
          Reducer.update_scroll_content_size(new_state)
        else
          new_state
        end

      # A buffer SWITCH (a different document behind the stable pane source)
      # must not inherit the previous document's scroll position — the view
      # would open scrolled to wherever the last buffer happened to be, and
      # every click would land offset by the stale scroll. Reset to origin.
      # Same-document updates keep scroll: typing must not yank the view.
      new_state =
        case incoming_uuid do
          nil ->
            new_state

          uuid when uuid == state.buffer_id and not cursor_or_content_changed? ->
            Reducer.keep_top_line(new_state, state)

          uuid when uuid == state.buffer_id ->
            new_state

          uuid ->
            restored_scroll = %{
              new_state.scroll
              | offset_x: Map.get(pane_view, :offset_x, 0),
                offset_y: Map.get(pane_view, :offset_y, 0)
            }

            switched =
              new_state
              |> Map.put(:buffer_id, uuid)
              # The previous document's spans do not describe this one; the
              # highlight source republishes for the new document shortly.
              |> Map.put(:highlights, nil)
              |> Map.put(:top_anchor, nil)
              |> Map.put(:scroll, Widgex.Scroll.ScrollState.clamp(restored_scroll))
              |> then(fn switched ->
                case pane_view do
                  %{top: top} -> Reducer.restore_top(switched, top)
                  _only_offsets -> switched
                end
              end)
              |> Map.put(:restored_view, Map.get(pane_view, :viewed?, true))
              |> State.reset_render_window()
              # A drag in flight belongs to the document it started in: its
              # anchor is that document's line and column. Carried over, the
              # next pointer move selected text in this one (QA B-362).
              |> Map.merge(%{
                text_drag: nil,
                text_drag_start: nil,
                scrollbar_drag: nil,
                scrollbar_drag_start: nil,
                scrollbar_drag_offset: nil
              })

            # A document with no remembered viewport (never shown before) has
            # nothing to restore: show its cursor — which is wherever the
            # opener put it, e.g. on a project-search match — not its top.
            if Map.get(pane_view, :viewed?, true),
              do: switched,
              else: State.reveal_cursor_centered(switched)
        end

      # Emit search_complete if search results changed
      old_matches = state.search_matches || []
      new_matches = new_search_matches || []
      # Always emit when we have a search query and match count changes
      if new_search_query != nil do
        old_count = length(old_matches)
        new_count = length(new_matches)

        # A buffer's first search counts as a change too: one switched to has
        # no matches, so 0 then 0 sent nothing, and the bar kept the old
        # buffer's count (QA B-357).
        if old_count != new_count or state.search_query == nil do
          send_parent_event(scene, {:search_complete, state.id, new_search_query, new_count})
        end
      end

      # Emit search_navigated if index changed
      if new_search_index != state.search_current_index and new_search_query != nil do
        total = length(new_matches)
        send_parent_event(scene, {:search_navigated, state.id, new_search_index, total})
      end

      # A document switch restores that document's independent viewport. Wheel
      # scrolling intentionally does not move the text cursor, so forcing the
      # cursor visible here would immediately destroy the restored offset.
      # Same-document cursor moves and edits still keep the live cursor on
      # screen. Retained PubSub snapshots and metadata-only republishes are
      # deliberately inert: a duplicate snapshot commonly follows a pane
      # switch and must not destroy the viewport we just restored.
      search_jump? =
        new_search_query != nil and
          (new_search_index != state.search_current_index or
             new_search_matches != state.search_matches)

      # The answer to a forwarded caret motion shows the caret even when the
      # caret stayed put (see mark_caret_motion/2).
      reveal_caret? = state.reveal_caret_on_next_snapshot == true
      go_to? = state.reveal_caret_on_next_snapshot == {:center, cursor}

      new_state =
        if reveal_caret? or go_to? or buffer_switched?,
          do: %{new_state | reveal_caret_on_next_snapshot: false},
          else: new_state

      new_state =
        cond do
          buffer_switched? -> new_state
          go_to? -> State.center_cursor(new_state)
          not cursor_or_content_changed? and not reveal_caret? -> new_state
          search_jump? -> State.reveal_cursor_centered(new_state)
          true -> State.ensure_cursor_visible(new_state)
        end

      # Another document's view is the one it was stored with.
      if not buffer_switched?, do: maybe_persist_view(state, new_state)
      update_scene(scene, state, new_state, if(buffer_switched?, do: :document, else: :user))
    else
      {:noreply, scene}
    end
  end

  defp maybe_persist_view(%State{dispatch: nil}, _new_state), do: :ok

  defp maybe_persist_view(old_state, new_state) do
    moved? =
      Map.take(old_state.scroll, [:offset_x, :offset_y]) !=
        Map.take(new_state.scroll, [:offset_x, :offset_y])

    if moved? or State.own_folds(old_state) != State.own_folds(new_state),
      do: GenServer.cast(new_state.dispatch, {:view_state, Reducer.stored_view(new_state)})
  end

  # ===== HANDLE CAST (for Scenic input routing) =====

  @doc """
  Handle input sent via GenServer.cast from Scenic.
  This is how Scenic delivers input when a component requests it.
  """
  def handle_cast({:user_input, input}, scene) do
    # Forward to handle_input
    handle_input(input, nil, scene)
  end

  @doc """
  Handle direct buffer state push from parent scene.
  Delegates to handle_info to reuse the PubSub update path.

  Called by `dispatch_to_active_buffer/2` in the root scene after a
  synchronous buffer action — allows the root scene to push state
  directly to the TextField without waiting for a PubSub broadcast.
  """
  def handle_cast({:state_change, buf_state}, scene) do
    handle_info({:buf_state_changes, buf_state}, scene)
  end

  # ===== HELPER FUNCTIONS =====

  defp put_decorations(scene, payload) do
    state = scene.assigns.state
    new_state = Reducer.put_decorations(state, payload)

    if new_state.decorations == state.decorations,
      do: {:noreply, assign(scene, state: new_state)},
      else: update_scene(scene, state, new_state, :layout)
  end

  defp put_annotations(scene, payload) do
    state = scene.assigns.state
    new_state = state |> Reducer.put_annotations(payload) |> still_hovered()

    cond do
      new_state.annotations == state.annotations ->
        {:noreply, assign(scene, state: new_state)}

      new_state.line_number_width == state.line_number_width ->
        {:noreply, redraw(scene, state, new_state)}

      # The text has another width, and may be wrapped otherwise.
      true ->
        update_scene(scene, state, Reducer.keep_top_line(new_state, state), :layout)
    end
  end

  # What is said of a line may be another thing now.
  defp still_hovered(%State{annotation_hover: nil} = state), do: state

  defp still_hovered(%State{annotation_hover: key, annotation_tip: line} = state) do
    known? = state.annotations != nil and is_map_key(state.annotations.notes, key)

    if known? and (line == nil or Annotations.at(state.annotations, line) == key),
      do: state,
      else: Reducer.drop_annotation_hover(state)
  end

  # Without a store the text changes here, by many roads that all lead to
  # update_scene/4: the decorations follow it in one place. The reducer sized
  # the content, and followed the caret, by where they were before.
  defp carry_decorations(%State{lines: lines}, %State{lines: lines} = new_state), do: new_state
  defp carry_decorations(_old, %State{input_mode: :store_backed} = new_state), do: new_state

  defp carry_decorations(_old, %State{decorations: nil, late_decorations: nil} = new_state),
    do: new_state

  defp carry_decorations(old_state, new_state) do
    old_state
    |> Reducer.carry_decorations(new_state)
    |> Reducer.update_scroll_content_size()
    |> State.ensure_cursor_visible()
  end

  # Tell the other half of a scroll link where this field went. `cause` says
  # who moved it:
  #
  #   :user      input, an edit, a jump the host asked for — reported
  #   :layout    decorations or settings re-laid the rows out. Both halves
  #              get those together, and if each reported they would trade
  #              places: only the focused one, holding its caret still, does
  #   :link      the other half did, by {:scroll_to, _} — never reported
  #   :document  another document, at its own offsets — never reported, and
  #              what the link last asked for was about the old one
  defp settle_link(_scene, _old_state, new_state, :link), do: new_state

  defp settle_link(_scene, _old_state, new_state, :document),
    do: %{new_state | linked_scroll: nil}

  defp settle_link(_scene, _old_state, %State{focused: false} = new_state, :layout),
    do: new_state

  defp settle_link(scene, %State{scroll: old}, %State{scroll: new} = new_state, cause) do
    if old.offset_x == new.offset_x and old.offset_y == new.offset_y do
      new_state
    else
      new_state = if cause == :user, do: %{new_state | restored_view: false}, else: new_state
      new_state = State.leave_link(new_state, old)

      if new_state.scroll_link,
        do: send_parent_event(scene, {:scrolled, new_state.id, State.link_offsets(new_state)})

      new_state
    end
  end

  defp update_scene(scene, old_state, new_state, cause \\ :user) do
    new_state = carry_decorations(old_state, new_state)

    # With one it has been done.
    new_state =
      if new_state.input_mode == :store_backed,
        do: new_state,
        else: Reducer.carry_annotations(old_state, new_state)

    # Before drawing: the other half draws at the same time, not after.
    new_state = settle_link(scene, old_state, new_state, cause)
    report_hidden_caret(scene, old_state, new_state)
    old_state = Renderer.prepare_display_cache(old_state)

    # Whatever moved the scroll (wheel, cursor-follow, a jump to a search
    # match) the render window must cover the viewport before drawing, or the
    # rows the user just scrolled to have no primitives. A no-op when the
    # viewport is still inside the buffered window.
    new_state =
      new_state
      |> State.advance_render_window()
      |> Renderer.prepare_display_cache()
      |> restart_blink_on_move(old_state)

    # A context menu is an overlay. Rebuild the complete graph when it opens,
    # closes, or changes hover so its group is emitted after every gutter and
    # content primitive. Incrementally deleting/re-adding just the menu left
    # Scenic's compiled content script above it: the panel background covered
    # the gutter while buffer glyphs still painted across the panel.
    graph =
      if old_state.gutter_menu || new_state.gutter_menu do
        Renderer.initial_render(Graph.build(), new_state)
      else
        Renderer.update_render(scene.assigns.graph, old_state, new_state)
      end

    scene =
      scene
      |> assign(state: new_state, graph: graph)
      |> push_graph(graph)

    {:noreply, scene}
  end

  # The caret has gone to a line that is not drawn (Right at the end of the line
  # above, a match found, a line gone to): the host is asked to show it.
  defp report_hidden_caret(_scene, %State{cursor: cursor}, %State{cursor: cursor}), do: :ok

  defp report_hidden_caret(scene, _old_state, %State{cursor: {line, _col}} = state) do
    if ScenicWidgets.TextField.Decorations.hidden?(state.decorations, line),
      do: send_parent_event(scene, {:hidden_line_reached, state.id, line})

    :ok
  end

  # A caret that moved is drawn at once and the blink starts over, as in
  # Sublime Text. A move during the blink's off half used to leave the caret
  # hidden at its new place for up to one blink, and its semantic entry at
  # the old place: Scenic leaves hidden primitives out (QA B-310).
  defp restart_blink_on_move(%State{cursor_timer: nil} = new_state, _old_state), do: new_state

  defp restart_blink_on_move(%State{cursor: cursor} = new_state, %State{cursor: cursor}),
    do: new_state

  defp restart_blink_on_move(%State{} = new_state, _old_state) do
    {:ok, :cancel} = :timer.cancel(new_state.cursor_timer)
    flush_blinks()
    {:ok, timer} = :timer.send_interval(new_state.cursor_blink_rate, :blink)
    %{new_state | cursor_timer: timer, cursor_visible: true}
  end

  # A tick queued before the cancel would hide the caret just shown.
  defp flush_blinks do
    receive do
      :blink -> flush_blinks()
    after
      0 -> :ok
    end
  end

  # ===== CLIPBOARD HELPERS =====

  defp clipboard_copy(text), do: ScenicWidgets.Clipboard.adapter().copy(text)
  defp clipboard_paste, do: ScenicWidgets.Clipboard.adapter().paste()

  defp clipboard_error(scene, operation, reason) do
    send_parent_event(scene, {:clipboard_error, operation, reason})
    {:noreply, scene}
  end

  # ===== SCENIC CALLBACKS =====

  @doc """
  Handle fetch requests - returns the full TextField state.
  This allows parent scenes to retrieve the TextField's current state
  before rebuilding graphs (e.g., on window resize).

  Returns: `{:ok, %ScenicWidgets.TextField.State{}}`
  """
  @impl Scenic.Scene
  def handle_fetch(_from, scene) do
    {:reply, {:ok, scene.assigns.state}, scene}
  end
end
