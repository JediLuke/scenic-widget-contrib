defmodule ScenicWidgets.RowPane do
  @moduledoc """
  A pane of rows under a header: a list or a tree of any length, with badges,
  counts, tick boxes and per-row buttons, driven by keyboard and mouse.

  The host describes everything and the pane draws it. Filtering, sorting,
  building a tree out of rows and shutting its branches are the host's: it
  sends flat rows in display order, each with its depth, and to change anything
  it sends them again. Only the rows around the viewport are ever drawn, so
  5,000 cost what 50 do.

      ScenicWidgets.RowPane.add_to_graph(graph,
        %{id: :changes, frame: frame, theme: %{tones: %{good: {120, 200, 120}}}, model: model},
        id: :changes, translate: frame.pin.point)

  ## Params

    * `:id` — names the pane in `{:focus_taken, id}`
    * `:frame` — a `Widgex.Frame`. Its size is the pane's; its pin must be
      where the host puts the component on screen (the semantic layer reads it)
    * `:model` — below
    * `:theme` — merged over `State.default_theme/0`. `:tones` maps the tone
      atoms used in the model to `{r, g, b}`; `:text`, `:dim` and `:heading`
      exist already. Colours are `{r, g, b}`; the font must be monospaced
    * `:tag` — what its events and the names of its parts begin with, `:row_pane`
      unless said: for a host with more than one pane to tell them apart
    * `:focused`, `:filter_text` — how it starts (`false`, `""`)

  ## The model

      %{
        rows: [row],
        selected_id: nil | term,
        busy?: false,                       # true: rows are out of date, and faded
        actions: :lit,                      # or :always; see below
        header: %{
          # A title makes the pane look like a SearchPane: small type, and a close
          # and a gear beside it. This key may be left out.
          title: "MY ROWS",
          # What is under the gear: rows of ScenicWidgets.Menu.Model, of which it
          # has the toggles, items, segmented controls and selects. No gear without.
          settings: [%Model.Toggle{id: :all, label: "Show all", checked?: false}],
          # What is chosen between, over everything else. May be left out.
          controls: [
            %{kind: :segmented,
              options: [%{id: :mine, label: "Mine", active?: true, tooltip: nil}]},
            # Looks like what it is: a border, a name, a chevron. `beside` is a
            # button next to it, as those in `buttons`, or nil.
            %{kind: :picker, id: :whose, caption: "Of", label: "Ann", tooltip: nil,
              beside: nil}
          ],
          lines: [%{text: "Title", tone: :text, id: nil}],   # with an id: clickable
                 # and with `link?: true` underlined, for that to be seen
                 # `parts: [{"one", :a}, {" and ", nil}]` too: each with an id of its own
          # On or off, under the lines. This key may be left out.
          toggles: [%{id: :all, label: "Show all", on?: false, tooltip: nil}],
          # Buttons with words on them, under those. This key may be left out.
          actions: [%{id: :go, label: "Go", tone: :text, enabled?: true, tooltip: nil}],
          close?: true,
          filter: nil | %{placeholder: "filter…"},
          buttons: [%{id: :tree, glyph: "≡", tooltip: "Show as a tree", active?: false}]
        },
        empty: nil | %{text: "Nothing here", action: nil | %{id: :clear, label: "Clear"}}
      }

  A row (every key is required, `expanded?` for a branch or a section only; and
  there may be a `tone:`, for the name):

      %{id: term, label: "a.ex", sublabel: nil | "lib", depth: 0,
        kind: :leaf | :branch | :section | :note, expanded?: true,
        badge: nil | %{text: "M", tone: :good},
        trailing: [%{text: "+12", tone: :good}],
        marker: nil | :dot, struck?: false, check: nil | boolean | :mixed,
        actions: [%{id: :undo, glyph: "x", tooltip: "Undo"}]}

  A row's actions are there while the pointer or the cursor is on it, in the
  place of its trailing texts; or, in a model with `actions: :always`, all the
  time and beside them. A `:note` is a row that says something: nothing happens
  when it is clicked.

  What is under a name makes every row two lines high; with `sublabels: :inline` in
  the model (`:under` if it is not) it is after the name, and they are one.

  A `:section` is a bar over a part of the list, like the one a search has its count
  on: its trailing texts are beside its name, and a click anywhere on it but on its
  actions asks to have it opened or shut.

  A button that cannot be used now has `enabled?: false`; the key may be left out.

  An action with a `key: :key_x` too answers that key, with Mod and Alt held,
  while its row is under the cursor and the keys are on the rows.

  A `check` of `:mixed` is neither: a dash in the box, which a click asks to
  have ticked. A model with a `check_key: :key_x` too has that key, with Mod and
  Alt held, do what a click on the cursor row's box does.

  A sublabel is a second line; if any row has one, all rows are two lines high.

  Glyphs are text in the theme's font, which must have them; `≡`, `⇅`, `▾` and
  `▸` are drawn whatever the font.

  ## Messages in (`Scenic.Scene.put_child/3`)

    * `{:set_model, model}`, `{:select, id | nil}`
    * `{:set_filter, text}` — silent: the host is not told what it just said
    * `{:update_frame, frame}`, `{:set_theme, theme}` (merged)
    * `{:show_at, id, pixels}` — scroll that row to so far below the top of the list
    * `:focus`, `{:focus, :rows | :filter}`, `:blur`, `:clear_hover`

  ## Events out

  With another `:tag` they begin with that.

    * `{:row_pane, :activate, id}` — a leaf clicked, or Enter
    * `{:row_pane, :preview, id}` — Space on a leaf
    * `{:row_pane, :toggle, id}` — a branch clicked, or Enter, Space, Left, Right
    * `{:row_pane, :check, id, boolean}` — the value asked for
    * `{:row_pane, :action, row_id, action_id}`
    * `{:row_pane, :header, id}` — anything in the header with an id, or the
      empty message's action
    * `{:row_pane, :filter_changed, text}`
    * `{:row_pane, :setting, id, value}` — of a toggle or a choice the value asked
      for, `:activate` for an item
    * `{:row_pane, :settings_open, boolean}`
    * `{:row_pane, :settings_rect, nil | %{x:, y:, width:, height:}}` — where the panel
      of settings is, in the host's coordinates, each time that changes: it hangs out
      of the pane, over what takes clicks of its own
    * `{:row_pane, :close}`, `{:row_pane, :escape}`
    * `{:row_pane, :clipboard_error, operation, reason}` — from the filter field
    * `{:focus_taken, id}` — clicked while it had no focus; it has taken it

  ## The keyboard

  With the pane focused, the keys are on the rows or in the filter field.
  Typing, Tab or a click moves them to the field; Up, Down, Page Up, Page Down
  or Tab moves them back. Enter and Escape mean the same in both.
  """

  use Scenic.Component, has_children: true

  alias ScenicWidgets.PrimaryModifier
  alias ScenicWidgets.RowPane.{Reducer, Renderer, Settings, State}
  alias ScenicWidgets.SearchPane
  alias Widgex.Scroll.{Drag, ScrollRenderer}

  @impl Scenic.Component
  def validate(%{id: _, frame: %Widgex.Frame{}, model: %{rows: _, header: _}} = data),
    do: {:ok, data}

  def validate(_data), do: {:error, "RowPane requires :id, :frame and :model"}

  @impl Scenic.Scene
  def init(scene, data, _opts) do
    state = State.new(data)
    graph = Renderer.render(state)

    # Clicks and pointer moves come through the background's own `input:`.
    # Asked for here too they would arrive twice.
    request_input(scene, [:key, :codepoint, :cursor_scroll])
    if state.focused, do: capture_input(scene, :codepoint)

    scene = scene |> assign(state: state, graph: graph, leaving: nil) |> push_graph(graph)
    register_semantic_elements(scene, state)
    {:ok, scene}
  end

  # Without this Scenic runs init again in the same process, which asks for the
  # input a second time, and every key arrives twice.
  @impl Scenic.Scene
  def handle_update(data, _opts, scene) do
    state =
      scene.assigns.state
      |> State.put_theme(Map.get(data, :theme, %{}))
      |> State.put_frame(data.frame)
      |> State.put_model(data.model)

    {:ok, redraw(scene, state)}
  end

  # ── From the parent ──────────────────────────────────────────────────────

  @impl Scenic.Scene
  def handle_put({:set_model, model}, scene),
    do: {:noreply, redraw(scene, State.put_model(scene.assigns.state, model))}

  def handle_put({:select, id}, scene),
    do: {:noreply, redraw(scene, State.select(scene.assigns.state, id))}

  def handle_put({:update_frame, frame}, scene),
    do: {:noreply, redraw(scene, State.put_frame(scene.assigns.state, frame))}

  def handle_put({:set_theme, theme}, scene),
    do: {:noreply, redraw(scene, State.put_theme(scene.assigns.state, theme))}

  def handle_put({:set_filter, text}, scene) when is_binary(text) do
    state = scene.assigns.state
    # Recorded first, so the field's own report of it is no news.
    {state, _events} = Reducer.filter(state, text)
    if state.header.filter, do: put_child(scene, Renderer.filter_id(), text)
    {:noreply, redraw(scene, state)}
  end

  def handle_put({:show_at, id, below}, scene),
    do: {:noreply, redraw(scene, State.show_at(scene.assigns.state, id, below))}

  def handle_put(:focus, scene), do: {:noreply, focus(scene, scene.assigns.state.keys)}

  def handle_put({:focus, keys}, scene) when keys in [:rows, :filter],
    do: {:noreply, focus(scene, keys)}

  def handle_put(:blur, scene) do
    state = scene.assigns.state
    if state.focused, do: release_input(scene, :codepoint)
    if state.keys == :filter, do: put_child(scene, Renderer.filter_id(), :blur)
    {:noreply, redraw(scene, %{state | focused: false, keys: :rows})}
  end

  def handle_put(:clear_hover, scene),
    do: {:noreply, redraw(scene, %{scene.assigns.state | hovered: nil})}

  # ── Focus ────────────────────────────────────────────────────────────────

  # A pane without a filter field has its keys on the rows, whatever is asked.
  defp focus(%{assigns: %{state: %State{header: %{filter: nil}}}} = scene, :filter),
    do: focus(scene, :rows)

  defp focus(scene, keys) do
    state = scene.assigns.state
    # Characters go to whoever captured them last, and nobody else.
    unless state.focused, do: capture_input(scene, :codepoint)
    hand_keys(scene, state.keys, keys)
    redraw(scene, %{state | focused: true, keys: keys})
  end

  defp hand_keys(_scene, :rows, :rows), do: :ok
  defp hand_keys(scene, _from, :filter), do: put_child(scene, Renderer.filter_id(), :focus)
  defp hand_keys(scene, :filter, :rows), do: put_child(scene, Renderer.filter_id(), :blur)

  # A click never reaches the host, which is the only one that can take the
  # keyboard off whatever has it.
  defp take_focus(%{assigns: %{state: %State{focused: true}}} = scene, keys),
    do: focus(scene, keys)

  defp take_focus(scene, keys) do
    send_parent_event(scene, {:focus_taken, scene.assigns.state.id})
    focus(scene, keys)
  end

  defp to_filter(scene, input) do
    {:ok, [field]} = child(scene, Renderer.filter_id())
    GenServer.cast(field, {:user_input, input})
    scene
  end

  # ── Keys ─────────────────────────────────────────────────────────────────

  @row_keys [:key_up, :key_down, :key_pageup, :key_pagedown]
  @enter [:key_enter, :key_kpenter]

  @impl Scenic.Scene
  def handle_input(
        {:key, {key, action, mods}},
        _id,
        %{assigns: %{state: %State{focused: true}}} = scene
      ),
      do:
        {:noreply,
         key(scene, scene.assigns.state, {key, action, PrimaryModifier.normalize(mods)})}

  def handle_input({:codepoint, {char, _mods}} = input, _id, scene) do
    case scene.assigns.state do
      %State{focused: false} -> {:noreply, scene}
      %State{keys: :filter} -> {:noreply, to_filter(scene, input)}
      %State{header: %{filter: nil}} -> {:noreply, scene}
      # Space on a row is a key of its own.
      _ when char == " " -> {:noreply, scene}
      _ -> {:noreply, scene |> focus(:filter) |> to_filter(input)}
    end
  end

  # The scrollbar's parts are primitives with input of their own.
  def handle_input(
        {:cursor_button, {:btn_left, 1, _mods, at}},
        {:scrollbar_y_thumb, :row_pane},
        scene
      ) do
    :ok = capture_input(scene, [:cursor_pos, :cursor_button])

    {:noreply, assign(scene, state: Drag.start(scene.assigns.state, :y, at))}
  end

  def handle_input(
        {:cursor_button, {:btn_left, 1, _mods, {_x, y}}},
        {:scrollbar_y_track, :row_pane},
        scene
      ) do
    state = scene.assigns.state
    # Scenic gives the pane's coordinates; the track starts under the header.
    along = y - State.header_height(state) - ScrollRenderer.padding()
    {:noreply, redraw(scene, Drag.page(state, State.body_frame(state), :y, along))}
  end

  def handle_input(
        {:cursor_pos, at},
        _id,
        %{assigns: %{state: %State{scrollbar_drag: :y} = state}} = scene
      ),
      do: {:noreply, redraw(scene, Drag.move(state, State.body_frame(state), at))}

  def handle_input(
        {:cursor_pos, at},
        _id,
        %{assigns: %{state: %State{settings_drag: {_, _}} = state}} = scene
      ),
      do: {:noreply, redraw(scene, Settings.drag(state, at))}

  # A selection being dragged out in the filter field, wherever it leads.
  def handle_input(
        {:cursor_pos, at},
        _id,
        %{assigns: %{state: %State{filter_drag?: true} = state}} = scene
      ),
      do: {:noreply, to_filter(scene, {:cursor_pos, in_filter(state, at)})}

  # `:dropdown_bg` is the panel of settings.
  @own [:row_pane_background, :dropdown_bg]

  def handle_input({:cursor_pos, at}, id, scene) when id in [nil | @own] do
    scene = if over_settings?(scene, at), do: stay(scene), else: leave(scene)
    {:noreply, redraw(scene, Reducer.hover(scene.assigns.state, at))}
  end

  # The pointer went to something that is not the pane, which gets no more moves.
  def handle_input({:cursor_leave, _at}, id, scene) when id in @own,
    do: {:noreply, scene |> leave() |> redraw(%{scene.assigns.state | hovered: nil})}

  def handle_input({:cursor_button, {:btn_left, 1, mods, at}}, id, scene) when id in @own,
    do: {:noreply, click(scene, State.hit_test(scene.assigns.state, at), {mods, at})}

  def handle_input({:cursor_button, {:btn_left, 0, mods, at}}, _id, scene) do
    state = scene.assigns.state

    cond do
      Drag.dragging?(state) ->
        :ok = release_input(scene, [:cursor_pos, :cursor_button])
        {:noreply, assign(scene, state: Drag.stop(state))}

      state.settings_drag != nil ->
        :ok = release_input(scene, [:cursor_pos, :cursor_button])
        {:noreply, assign(scene, state: %{state | settings_drag: nil})}

      state.filter_drag? ->
        :ok = release_input(scene, [:cursor_pos, :cursor_button])
        to_filter(scene, {:cursor_button, {:btn_left, 0, mods, in_filter(state, at)}})
        {:noreply, assign(scene, state: %{state | filter_drag?: false})}

      true ->
        {:noreply, scene}
    end
  end

  # Two shapes, by driver. The wheel is heard from the whole window.
  def handle_input({:cursor_scroll, {{_dx, dy}, at}}, _id, scene),
    do: {:noreply, wheel(scene, dy, at)}

  def handle_input({:cursor_scroll, {_dx, dy, x, y}}, _id, scene),
    do: {:noreply, wheel(scene, dy, {x, y})}

  def handle_input(_input, _id, scene), do: {:noreply, scene}

  defp key(scene, %State{keys: :rows} = state, {:key_tab, 1, []}) do
    if state.header.filter, do: focus(scene, :filter), else: scene
  end

  defp key(scene, %State{keys: :filter}, {:key_tab, 1, _mods}), do: focus(scene, :rows)

  # Rubbing out what was typed does not need the field clicked first.
  defp key(scene, %State{keys: :rows, header: %{filter: %{}}}, {:key_backspace, 1, _mods} = key),
    do: scene |> focus(:filter) |> to_filter({:key, key})

  defp key(scene, %State{keys: :rows} = state, {key, 1, [_, _] = mods}) do
    if Enum.sort(mods) == [:alt, :ctrl],
      do: state |> Reducer.action_key(key) |> settle(scene),
      else: scene
  end

  defp key(scene, %State{keys: :rows}, {key, action, []}) when action > 0,
    do: reduce(scene, &Reducer.key(&1, key), key, action)

  defp key(scene, %State{keys: :filter}, {key, action, []}) when key in @row_keys and action > 0,
    do: scene |> focus(:rows) |> reduce(&Reducer.key(&1, key), key, action)

  defp key(scene, %State{keys: :filter}, {key, 1, []}) when key in [:key_esc | @enter],
    do: reduce(scene, &Reducer.key(&1, key), key, 1)

  defp key(scene, %State{keys: :filter}, key), do: to_filter(scene, {:key, key})
  defp key(scene, _state, _key), do: scene

  # A held arrow keeps moving; a held Enter opens one thing.
  @moving @row_keys ++ [:key_home, :key_end]
  defp reduce(scene, _fun, key, action) when action > 1 and key not in @moving, do: scene
  defp reduce(scene, fun, _key, _action), do: scene.assigns.state |> fun.() |> settle(scene)

  defp settle({state, events}, scene) do
    scene = redraw(scene, state)
    Enum.each(events, &send_parent_event(scene, Tuple.insert_at(&1, 0, state.tag)))
    scene
  end

  # ── The mouse ────────────────────────────────────────────────────────────

  # The panel of settings goes when something else is pressed, which then does what
  # it does as well. But for the gear, which would open it again.
  defp click(%{assigns: %{state: %State{settings_open?: true} = state}} = scene, target, press)
       when target != :gear and target != :panel and
              not (is_tuple(target) and elem(target, 0) in [:setting, :bar]) do
    state |> Settings.open(false) |> settle(scene) |> click(target, press)
  end

  defp click(scene, {:bar, :thumb}, {_mods, at}) do
    :ok = capture_input(scene, [:cursor_pos, :cursor_button])
    assign(scene, state: Settings.grab(scene.assigns.state, at))
  end

  # The keys stay where they are.
  defp click(scene, target, _press)
       when target == :panel or (is_tuple(target) and elem(target, 0) in [:setting, :bar]),
       do: scene.assigns.state |> Settings.press(target) |> settle(scene)

  defp click(scene, :filter, {mods, at}) do
    scene = take_focus(scene, :filter)
    state = scene.assigns.state
    :ok = capture_input(scene, [:cursor_pos, :cursor_button])

    scene
    |> to_filter({:cursor_button, {:btn_left, 1, mods, in_filter(state, at)}})
    |> assign(state: %{state | filter_drag?: true})
  end

  # Escape is to shut the panel, so the pane has the keyboard; and whoever was typing
  # in the filter goes on there.
  defp click(scene, :gear, _press) do
    scene = take_focus(scene, scene.assigns.state.keys)
    scene.assigns.state |> Reducer.click(:gear) |> settle(scene)
  end

  defp click(scene, target, _press) do
    scene = take_focus(scene, :rows)
    scene.assigns.state |> Reducer.click(target) |> settle(scene)
  end

  defp in_filter(state, {x, y}) do
    rect = State.filter_rect(state)
    {x - rect.x, y - rect.y}
  end

  defp wheel(scene, dy, at) do
    state = scene.assigns.state

    cond do
      state.settings_open? and Settings.over?(state, at) ->
        redraw(scene, Settings.wheel(state, dy))

      # Whoever scrolls what is behind a menu has finished with the menu.
      state.settings_open? ->
        state |> Settings.open(false) |> settle(scene)

      State.inside?(state, at) ->
        redraw(scene, Reducer.wheel(state, dy, at))

      true ->
        scene
    end
  end

  # ── The panel of settings ────────────────────────────────────────────────
  #
  # Like a menu it goes when the pointer has left it for a moment, though not while
  # the pointer is still on the gear.

  @leave_ms 220

  defp over_settings?(%{assigns: %{state: %State{settings_open?: false}}}, _at), do: true
  defp over_settings?(scene, at), do: Settings.over?(scene.assigns.state, at)

  defp leave(%{assigns: %{leaving: nil, state: %State{settings_open?: true}}} = scene) do
    ref = make_ref()
    Process.send_after(self(), {:settings_left, ref}, @leave_ms)
    assign(scene, leaving: ref)
  end

  defp leave(scene), do: scene

  defp stay(scene), do: assign(scene, leaving: nil)

  @impl GenServer
  def handle_info({:settings_left, ref}, %{assigns: %{leaving: ref, state: state}} = scene) do
    scene = assign(scene, leaving: nil)

    if state.settings_open?,
      do: {:noreply, state |> Settings.open(false) |> settle(scene)},
      else: {:noreply, scene}
  end

  # The pointer came back.
  def handle_info({:settings_left, _stale}, scene), do: {:noreply, scene}

  # ── From the filter field ────────────────────────────────────────────────

  @impl Scenic.Scene
  def handle_event({:text_changed, :row_pane_filter_field, text}, _from, scene),
    do: {:noreply, scene.assigns.state |> Reducer.filter(text) |> settle(scene)}

  def handle_event({:clipboard_error, operation, reason}, _from, scene) do
    send_parent_event(scene, {scene.assigns.state.tag, :clipboard_error, operation, reason})
    {:noreply, scene}
  end

  # The field's focus is the pane's doing, and the pane has said so.
  def handle_event(_event, _from, scene), do: {:noreply, scene}

  # ── Drawing ──────────────────────────────────────────────────────────────

  defp redraw(%{assigns: %{state: state}} = scene, state), do: scene

  defp redraw(scene, state) do
    old = scene.assigns.state
    rect = Settings.rect(state)

    if rect != Settings.rect(old),
      do: send_parent_event(scene, {state.tag, :settings_rect, rect})

    graph = Renderer.update(scene.assigns.graph, old, state)
    scene = scene |> assign(state: state, graph: graph) |> push_graph(graph)

    if state.header.filter && old.header.filter &&
         Renderer.filter_settings(old) != Renderer.filter_settings(state),
       do:
         put_child(
           scene,
           Renderer.filter_id(),
           {:update_settings, Renderer.filter_settings(state)}
         )

    register_semantic_elements(scene, state)
    scene
  end

  # ── Names for what is drawn ──────────────────────────────────────────────

  @doc """
  The name something in the pane has in the semantic layer: `:row_pane_close`,
  `:row_pane_gear`, `:row_pane_filter`, `{:setting, id}` as `:row_pane_setting_<id>`
  and a choice of it as `:row_pane_setting_<id>_<value>`, `{:header, id}` as `:row_pane_header_<id>`, and by row id
  `{:row, id}`, `{:toggle, id}`, `{:check, id}` and `{:action, id, action_id}`
  as `:row_pane_row_<id>`, `:row_pane_toggle_<id>`, `:row_pane_check_<id>` and
  `:row_pane_action_<action_id>_<id>`. The parts of a tuple id are joined by
  `_`; a name past an atom's 255 characters is shortened as SearchPane's are.
  A pane with another `:tag` has names that begin with that.
  """
  def semantic_id(tag \\ :row_pane, part)
  def semantic_id(tag, part) when part in [:close, :gear, :filter], do: name("#{tag}_#{part}")
  def semantic_id(tag, {kind, id}), do: name("#{tag}_#{kind}_#{text(id)}")

  def semantic_id(tag, {:action, id, action_id}),
    do: name("#{tag}_action_#{text(action_id)}_#{text(id)}")

  defp name(text), do: SearchPane.path_atom(text)

  defp text(id) when is_binary(id) or is_atom(id) or is_number(id), do: to_string(id)
  defp text(id) when is_tuple(id), do: id |> Tuple.to_list() |> Enum.map_join("_", &text/1)
  defp text(id), do: inspect(id)

  defp register_semantic_elements(
         %{viewport: %{semantic_enabled: true} = viewport},
         state
       ) do
    {pin_x, pin_y} = state.frame.pin.point
    pane = state.id

    entries =
      for {id, x, y, w, h, label, value} <-
            header_names(state) ++ body_names(state) ++ settings_names(state),
          into: %{} do
        {{{:row_pane, pane}, id},
         %Scenic.Semantic.Compiler.Entry{
           id: id,
           type: :button,
           module: nil,
           parent_id: nil,
           children: [],
           local_bounds: %{left: x, top: y, width: w, height: h},
           screen_bounds: %{left: pin_x + x, top: pin_y + y, width: w, height: h},
           clickable: true,
           focusable: false,
           label: label,
           role: :button,
           value: value,
           hidden: false,
           z_index: 0
         }}
      end

    # The new ones over the old, and only then the old ones out: a lookup in
    # between finds what never left the screen.
    :ets.insert(viewport.semantic_table, Map.to_list(entries))
    :ets.insert(viewport.semantic_index, for({{_, id} = key, _} <- entries, do: {id, key}))

    for [id] <- :ets.match(viewport.semantic_table, {{{:row_pane, pane}, :"$1"}, :_}),
        key = {{:row_pane, pane}, id},
        not is_map_key(entries, key) do
      :ets.delete(viewport.semantic_table, key)
      :ets.delete_object(viewport.semantic_index, {id, key})
    end

    :ok
  end

  defp register_semantic_elements(_scene, _state), do: :ok

  defp settings_names(state) do
    for {part, x, y, w, h, label, value} <- Settings.names(state),
        do: {semantic_id(state.tag, part), x, y, w, h, label, value}
  end

  defp header_names(state) do
    for %{x: x, y: y, w: w, h: h} = widget <- State.header_widgets(state),
        {id, label, value} <- header_name(widget, state),
        do: {semantic_id(state.tag, id), x, y, w, h, label, value}
  end

  defp header_name(%{id: :title}, _state), do: []
  defp header_name(%{id: :gear}, state), do: [{:gear, "Settings", state.settings_open?}]
  defp header_name(%{id: :close}, _state), do: [{:close, "Close", nil}]
  defp header_name(%{id: :filter}, state), do: [{:filter, "Filter", state.filter_text}]

  defp header_name(%{id: {:button, id}, button: b}, _),
    do: [{{:header, id}, b.tooltip, b.active?}]

  defp header_name(%{id: {:action, id}, action: a}, _),
    do: [{{:header, id}, a.label, a.enabled?}]

  defp header_name(%{id: {:option, id}, option: o}, _),
    do: [{{:header, id}, o.label, o.active?}]

  defp header_name(%{id: {:picker, id}, picker: p}, _),
    do: [{{:header, id}, "#{p.caption} #{p.label}", nil}]

  defp header_name(%{id: {:toggle, id}, toggle: t}, _),
    do: [{{:header, id}, t.label, t.on?}]

  defp header_name(%{line: %{id: nil}}, _state), do: []
  defp header_name(%{line: line}, _state), do: [{{:header, line.id}, line.text, nil}]

  defp body_names(%State{rows: {}} = state) do
    top = State.header_height(state)

    case State.empty_layout(state) do
      %{action: %{id: {:button, id}} = a} ->
        [{semantic_id(state.tag, {:header, id}), a.x, top + a.y, a.w, a.h, a.label, nil}]

      _ ->
        []
    end
  end

  # Only rows that can be clicked: the ones drawn past the edges cannot.
  defp body_names(%State{} = state) do
    top = State.header_height(state)
    height = State.row_height(state)
    foot = state.frame.size.height

    for index <- State.visible_indexes(state),
        y = top + index * height - state.scroll.offset_y,
        y + height / 2 > top and y + height / 2 < foot,
        name <- row_names(State.row_layout(state, index), y, height, state),
        do: name
  end

  defp row_names(%{row: row} = layout, y, height, state) do
    badge = row.badge && row.badge.text

    part = fn id, rect, label, value ->
      {semantic_id(state.tag, id), rect.x, y + rect.y, rect.w, rect.h, label, value}
    end

    [
      {semantic_id(state.tag, {:row, row.id}), 0, y, state.frame.size.width, height, row.label,
       badge}
    ] ++
      if(layout.toggle,
        do: [part.({:toggle, row.id}, layout.toggle, "Expand or collapse", row.expanded?)],
        else: []
      ) ++
      if(layout.check, do: [part.({:check, row.id}, layout.check, "Tick", row.check)], else: []) ++
      for a <- layout.actions, do: part.({:action, row.id, a.id}, a, a.action.tooltip, nil)
  end
end
