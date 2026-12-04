defmodule ScenicWidgets.MenuBar do
  @moduledoc """
  A menu bar component with dropdown menus, following the renderizer pattern.
  This component avoids flickering by pre-rendering all dropdowns and toggling visibility.

  ## Features
  - Click to open/close dropdowns
  - Hover-to-switch between open menus
  - Nested sub-menus with smooth navigation
  - Keyboard support (Escape to close)
  - Action callbacks for deterministic testing
  - MCP semantic element registration for automation

  ## Usage

      menu_map = [
        {:sub_menu, "File", [
          {"new_file", "New File"},
          {"open_file", "Open File"},
          {:sub_menu, "Recent Files", [
            {"recent_1", "Document 1.txt"},
            {"recent_2", "Project Notes.md"}
          ]},
          {"save", "Save"}
        ]},
        {:sub_menu, "Edit", [
          {"undo", "Undo"},
          {"redo", "Redo"}
        ]}
      ]

      graph
      |> MenuBar.add_to_graph(
        %{
          frame: frame,
          menu_map: menu_map
        },
        id: :my_menu_bar
      )

  ## Menu Item Formats

  Menu items support two formats:

  ### 2-tuple format (Event-based)
      {"item_id", "Label"}

  When clicked, sends `{:menu_item_clicked, "item_id"}` event to parent scene.

  ### 3-tuple format (Action callback)
      {"item_id", "Label", fn -> IO.puts("Action!") end}

  When clicked, executes the function immediately AND sends the event to parent.
  This is useful for:
  - Deterministic testing (send message to test process)
  - Direct state updates
  - Logging/analytics

  Example with action callbacks:

      test_pid = self()
      menu_map = [
        {:sub_menu, "File", [
          {"new_file", "New File", fn ->
            send(test_pid, {:action, :new_file})
          end},
          {"save", "Save", fn ->
            save_document()
          end}
        ]}
      ]

  ## Options

  - `:ignore_press_after_item_ms` - For this many milliseconds after an item
    is chosen the bar swallows a left press inside the closed dropdown, on the
    chosen item's own row or within 4 px of the press that chose it (with its
    release), so the second press of a double-click on the item, drift and
    all, and any further press there in the window, does not act on what was
    under the dropdown (default 0: off). The first other press in that window (elsewhere,
    or on a dialog the item opened) is passed on to what is under it. A right
    or middle press in the window is dropped.

  ## Events

  MenuBar sends these events to the parent scene:
  - `{:menu_item_clicked, item_id}` - When a menu item is clicked

  The parent scene handles these via `handle_event/3`:

      def handle_event({:menu_item_clicked, item_id}, _from, scene) do
        case item_id do
          "new_file" -> # Handle new file action
          "save" -> # Handle save action
          _ -> :ok
        end
        {:noreply, scene}
      end
  """
  use Scenic.Component, has_children: false
  require Logger

  alias ScenicWidgets.MenuBar.{State, OptimizedRenderizer, Reducer, Api}
  alias Scenic.Graph


  def validate(data) when is_map(data) do
    # Required: frame and menu_map
    case {Map.get(data, :frame), Map.get(data, :menu_map)} do
      {%{pin: _, size: _}, menu_map} when is_list(menu_map) ->
        # Convert old format [{:sub_menu, label, items}, ...] to new format
        converted_map = convert_menu_map(menu_map)
        {:ok, Map.put(data, :menu_map, converted_map)}
      {%{pin: _, size: _}, menu_map} when is_map(menu_map) ->
        {:ok, data}
      _ ->
        {:error, "MenuBar requires :frame and :menu_map"}
    end
  end

  # Convert old menu format to new format
  defp convert_menu_map(menu_list) when is_list(menu_list) do
    menu_list
    |> Enum.with_index()
    |> Enum.reduce(%{}, fn {item, index}, acc ->
      case item do
        {:sub_menu, label, items} ->
          # Generate unique menu ID based on label and index
          menu_id = String.to_atom("menu_#{index}_#{String.downcase(String.replace(label, " ", "_"))}")
          # Convert items to ensure they're in the correct format
          converted_items = convert_menu_items(items)
          Map.put(acc, menu_id, {label, converted_items})
        {label, items} when is_binary(label) and is_list(items) ->
          # Also handle simple tuple format
          menu_id = String.to_atom("menu_#{index}_#{String.downcase(String.replace(label, " ", "_"))}")
          converted_items = convert_menu_items(items)
          Map.put(acc, menu_id, {label, converted_items})
        _ ->
          acc
      end
    end)
  end

  # Convert menu items to ensure they're in the correct {id, label} or {id, label, action} format
  defp convert_menu_items(items) when is_list(items) do
    Enum.map(items, fn item ->
      result = case item do
        # Already in 3-tuple format with action
        {id, label, action} when is_binary(id) and is_binary(label) and is_function(action, 0) ->
          item

        # A disabled item: drawn dim, chooses nothing
        {id, label, :disabled} when is_binary(id) and is_binary(label) ->
          item

        # A separator: a thin rule between groups of items, chooses nothing
        :separator ->
          item

        # Already in 2-tuple format {id, label}
        {id, label} when is_binary(id) and is_binary(label) ->
          item

        # 2-tuple format with function: {label, function} -> {id, label, function}
        # Use label as both ID and display text
        {label, action} when is_binary(label) and is_function(action, 0) ->
          # Generate ID from label
          id = label
               |> String.downcase()
               |> String.replace(~r/[^a-z0-9]+/, "_")
               |> String.trim("_")
          {id, label, action}

        # Sub-menu: recursively convert items
        {:sub_menu, label, sub_items} ->
          {:sub_menu, label, convert_menu_items(sub_items)}

        # Pass through anything else unchanged
        other ->
          Logger.warning("  - Unexpected format: #{inspect(other)}")
          other
      end
      result
    end)
  end

  @impl Scenic.Component
  def init(scene, data, _opts) do
    # Logger.debug("🎯 ScenicWidgets.MenuBar component initializing (regular MenuBar, NOT Enhanced)")
    # Logger.debug("MenuBar init called with data: #{inspect(data)}")

    # Initialize component state
    state = State.new(data)

    # Initial render with all elements pre-rendered
    graph = OptimizedRenderizer.initial_render(Graph.build(), state)

    scene =
      scene
      |> assign(data: data, state: state, graph: graph, press_guard: nil)
      |> push_graph(graph)

    # Request keyboard input for Escape key handling
    # Cursor input comes through hit testing on primitives, so we don't request it here
    request_input(scene, [:key])

    # Register semantic elements for MCP interaction
    register_semantic_elements(scene, state)

    # Logger.debug("MenuBar initialized successfully")

    {:ok, scene}

  end

  # @impl Scenic.Scene
  # def handle_put({:cursor_pos, coords}, scene) do
  #   Logger.debug("MenuBar received cursor_pos via handle_put: #{inspect(coords)}")
  #   state = scene.assigns.state

  #   # Update hover state
  #   new_state = Reducer.handle_cursor_pos(state, coords)

  #   scene = if new_state != state do
  #     Logger.debug("MenuBar state changed: active_menu #{state.active_menu} -> #{new_state.active_menu}")
  #     # Update only changed elements
  #     graph = OptimizedRenderizer.update_render(scene.assigns.graph, state, new_state)

  #     scene
  #     |> assign(state: new_state, graph: graph)
  #     |> push_graph(graph)
  #   else
  #     scene
  #   end

  #   {:noreply, scene}
  # end

  # def handle_put({:click, coords}, scene) do
  #   Logger.debug("MenuBar received click via handle_put: #{inspect(coords)}")
  #   state = scene.assigns.state

  #   # Handle click
  #   scene = case Reducer.handle_click(state, coords) do
  #     {:menu_item_clicked, item_id, new_state} ->
  #       # Send event to parent
  #       send_parent_event(scene, {:menu_item_clicked, item_id})

  #       graph = OptimizedRenderizer.update_render(scene.assigns.graph, state, new_state)

  #       scene
  #       |> assign(state: new_state, graph: graph)
  #       |> push_graph(graph)

  #     {:noop, new_state} ->
  #       graph = OptimizedRenderizer.update_render(scene.assigns.graph, state, new_state)

  #       scene
  #       |> assign(state: new_state, graph: graph)
  #       |> push_graph(graph)
  #   end

  #   {:noreply, scene}
  # end

  # A host that names the bar (`{MenuBar, data, name}`) and re-renders hands
  # it the props again here instead of restarting it. Without this Scenic ran
  # init/3 again, and a host without a name got a new process: either way the
  # whole bar was rebuilt and re-registered on every host redraw (Merlinex: a
  # card open, every search key). The same props cost nothing and leave an open
  # menu open; new props (a menu item added) rebuild the bar as init does.
  @impl Scenic.Scene
  def handle_update(data, _opts, %{assigns: %{data: data}} = scene) do
    {:noreply, scene}
  end

  def handle_update(data, _opts, scene) do
    if scene.assigns.state.active_menu do
      release_input(scene)
      notify_open_close(scene, scene.assigns.state.active_menu, nil)
    end

    state = State.new(data)
    graph = OptimizedRenderizer.initial_render(Graph.build(), state)

    scene =
      scene
      |> assign(data: data, state: state, graph: graph)
      |> push_graph(graph)

    register_semantic_elements(scene, state)

    {:noreply, scene}
  end

  def handle_put(:close_all_menus, scene) do
    # Logger.debug("MenuBar received :close_all_menus via handle_put")
    state = scene.assigns.state

    # Close all menus
    scene = if state.active_menu do
      # Release input capture when closing menus
      release_input(scene)

      new_state = %{state | active_menu: nil, hovered_item: nil, hovered_dropdown: nil, active_sub_menus: %{}}
      graph = OptimizedRenderizer.update_render(scene.assigns.graph, state, new_state)

      notify_open_close(scene, state.active_menu, nil)

      scene
      |> assign(state: new_state, graph: graph)
      |> push_graph(graph)
    else
      scene
    end

    {:noreply, scene}
  end

  def handle_put({:set_active_menu, menu_id}, scene) do
    # Logger.debug("MenuBar received {:set_active_menu, #{inspect(menu_id)}} via handle_put")
    state = scene.assigns.state
    new_state = Api.set_active_menu(state, menu_id)
    put_capture_transition(state.active_menu, new_state.active_menu, scene)
    notify_open_close(scene, state.active_menu, new_state.active_menu)

    graph = OptimizedRenderizer.update_render(scene.assigns.graph, state, new_state)

    scene =
      scene
      |> assign(state: new_state, graph: graph)
      |> push_graph(graph)

    {:noreply, scene}
  end

  def handle_put(_value, scene) do
    # Ignore unknown values
    {:noreply, scene}
  end

  # A menu the host opened (Merlinex's F10) takes the presses and the keys as
  # one opened by a press on its header does, so a press outside it closes it
  # and does nothing else, and a letter typed reaches no field under it
  # (Merlinex M-539, F-442). Not the pointer's moves: the pointer is wherever
  # the hand left it, and a nudge outside the menu would close a menu the
  # keyboard opened; over the menu the rows still light by their own input.
  defp put_capture_transition(nil, new_menu, scene) when not is_nil(new_menu),
    do: :ok = capture_input(scene, [:cursor_button, :key, :codepoint])

  defp put_capture_transition(old_menu, nil, scene) when not is_nil(old_menu),
    do: :ok = release_input(scene)

  defp put_capture_transition(_old, _new, _scene), do: :ok

  # Every input passes the lock-key door first: a press with Caps Lock or Num
  # Lock on is the same press (ScenicWidgets.LockKeys, Merlinex M-561).
  @impl Scenic.Scene
  def handle_input(input, context, scene),
    do: handle_pressed_input(ScenicWidgets.LockKeys.normalize_press(input), context, scene)

  defp handle_pressed_input({:cursor_pos, coords}, _context, scene) do
    state = scene.assigns.state
    new_state = Reducer.handle_cursor_pos(state, coords)

    if new_state != state do
      # Handle input capture if menu closed due to cursor leaving area
      if state.active_menu != nil and new_state.active_menu == nil do
        Logger.debug("🎯 MenuBar: cursor_pos caused menu close at coords #{inspect(coords)}")
        release_input(scene)
        notify_open_close(scene, state.active_menu, nil)
      end

      graph = OptimizedRenderizer.update_render(scene.assigns.graph, state, new_state)
      scene = scene
      |> assign(state: new_state, graph: graph)
      |> push_graph(graph)
      {:noreply, scene}
    else
      {:noreply, scene}
    end
  end

  # Just after an item was chosen the bar holds the pointer's presses for
  # `ignore_press_after_item_ms` (see `arm_press_guard/2`): a press on the
  # chosen item's row (as the menu stood when it was chosen) or within
  # @double_press_px of the press that chose it, off the bar's headers, is the
  # second (or third) press of a double-click on the item, and is swallowed
  # with its release, so it does not act on whatever was under the closed
  # dropdown (Merlinex M-288, F-218; M-307, F-234: a hand drifts 5 px and
  # more; M-313, F-240: every such press until the window ends). Any
  # other press ends the guard and goes back through the viewport to what is
  # under it (a header, the prompt or dialog the item opened). A swallowed
  # press starts the window again (`guard_timer/1`): a slow triple-click, each
  # press within the double-click time of the one before, is one gesture, so
  # its third press does not reach the dialog the item opened as an outside
  # press and close it (Merlinex M-524, F-428).
  defp handle_pressed_input({:cursor_button, {:btn_left, 1, _mods, coords}} = press, _context,
        %{assigns: %{press_guard: {:armed, _ref, chosen}}} = scene) do
    if press_swallowed?(scene.assigns.state, chosen, coords) do
      ref = guard_timer(Map.fetch!(scene.assigns.data, :ignore_press_after_item_ms))
      {:noreply, assign(scene, press_guard: {:until_release, ref, chosen})}
    else
      :ok = release_input(scene)
      # Both casts go to the viewport in order: the capture is gone when the
      # press is routed again.
      :ok = Scenic.ViewPort.Input.send(scene.viewport, press)
      {:noreply, assign(scene, press_guard: nil)}
    end
  end

  # A swallowed press's release arms the guard again for the rest of its
  # window, so a third press of a sloppy or bouncing hand on the item is
  # swallowed too (Merlinex M-313, F-240).
  defp handle_pressed_input({:cursor_button, {:btn_left, 0, _mods, _coords}}, _context,
        %{assigns: %{press_guard: {:until_release, ref, chosen}}} = scene) do
    {:noreply, assign(scene, press_guard: {:armed, ref, chosen})}
  end

  defp handle_pressed_input({:cursor_button, {:btn_left, 1, [], coords}}, _context, scene) do
    Logger.debug("🎯 MenuBar: click at #{inspect(coords)}, active_menu=#{inspect(scene.assigns.state.active_menu)}")
    state = scene.assigns.state
    old_active_menu = state.active_menu

    case Reducer.handle_click(state, coords) do
      {:menu_item_clicked, item_id, new_state} ->
        Logger.debug("🎯 MenuBar: menu item clicked: #{inspect(item_id)}")
        # Menu closed - release input capture
        if old_active_menu != nil do
          release_input(scene)
        end

        scene = arm_press_guard(scene, {coords, state, item_id})

        # Send event to parent
        send_parent_event(scene, {:menu_item_clicked, item_id})
        # After the item, so a dialog the item opens is already up when the
        # host hears the menu closed (the keyboard stays with the dialog).
        notify_open_close(scene, old_active_menu, new_state.active_menu)

        # Update the graph
        graph = OptimizedRenderizer.update_render(scene.assigns.graph, state, new_state)
        scene = scene
        |> assign(state: new_state, graph: graph)
        |> push_graph(graph)
        {:noreply, scene}

      {:noop, new_state} ->
        Logger.debug("🎯 MenuBar: noop, old_active=#{inspect(old_active_menu)}, new_active=#{inspect(new_state.active_menu)}")
        # Handle input capture transitions
        scene = handle_input_capture_transition(scene, old_active_menu, new_state.active_menu)
        notify_open_close(scene, old_active_menu, new_state.active_menu)

        graph = OptimizedRenderizer.update_render(scene.assigns.graph, state, new_state)
        scene = scene
        |> assign(state: new_state, graph: graph)
        |> push_graph(graph)
        {:noreply, scene}
    end
  end

  # A right or middle press, or a left press with a modifier held (Shift,
  # Ctrl, Alt), while a menu is open: the bar holds the pointer
  # (`put_capture_transition/3`, `handle_input_capture_transition/3`), so the
  # press comes here wherever it lands. Outside the menu it closes it, as a
  # plain left press there does; on the bar or in the menu it is swallowed
  # (Merlinex M-552, F-455; M-556: it fell into the catch-all and the menu
  # stayed open).
  defp handle_pressed_input({:cursor_button, {button, 1, mods, coords}}, _context,
        %{assigns: %{state: %{active_menu: open}}} = scene)
      when (button in [:btn_right, :btn_middle] or (button == :btn_left and mods != [])) and
             not is_nil(open) do
    state = scene.assigns.state
    new_state = Reducer.handle_other_press(state, coords)
    scene = handle_input_capture_transition(scene, open, new_state.active_menu)
    notify_open_close(scene, open, new_state.active_menu)
    {:noreply, put_state(scene, state, new_state)}
  end

  @double_press_px 4

  @doc """
  Whether a press at `coords`, while the bar guards the moment after an item
  was chosen, is swallowed: it hits nothing on the bar `state` (no header),
  and it lands on the chosen item's own row, as the menu stood (`open`) when
  the press at `item_point` chose `item_id`, or within #{@double_press_px} px
  of that press. Either way it is the second press of a double-click on the
  item, however far the hand drifted inside the row.
  """
  def press_swallowed?(%State{} = state, {{ix, iy}, %State{} = open, item_id}, {x, y} = coords) do
    on_item? =
      (abs(x - ix) <= @double_press_px and abs(y - iy) <= @double_press_px) or
        State.item_at(open, coords) == item_id

    on_item? and Reducer.handle_click(state, coords) == {:noop, state}
  end

  # A host that sets `ignore_press_after_item_ms` (default 0, off) in the
  # bar's data has the bar take the pointer's presses for that long after an
  # item was chosen (`chosen`: the press's point, the menu as it stood, the
  # item); `handle_input/3` swallows every press on that item until the window
  # ends and passes the first other press on.
  defp arm_press_guard(scene, chosen) do
    case Map.get(scene.assigns.data, :ignore_press_after_item_ms, 0) do
      0 ->
        scene

      ms when is_integer(ms) and ms > 0 ->
        :ok = capture_input(scene, [:cursor_button])
        assign(scene, press_guard: {:armed, guard_timer(ms), chosen})
    end
  end

  # The guard's window: `{:end_press_guard, ref}` after `ms`. A timer whose
  # ref is no longer the guard's (a swallowed press started a new window)
  # ends nothing when it fires.
  defp guard_timer(ms) when is_integer(ms) and ms > 0 do
    ref = make_ref()
    Process.send_after(self(), {:end_press_guard, ref}, ms)
    ref
  end

  @impl true
  def handle_info({:end_press_guard, ref}, %{assigns: %{press_guard: {:armed, ref, _}}} = scene),
    do: end_press_guard(scene)

  def handle_info({:end_press_guard, ref}, %{assigns: %{press_guard: {:until_release, ref, _}}} = scene),
    do: end_press_guard(scene)

  # A guard that already ended (a press on a header, its release), or a
  # window a swallowed press started again.
  def handle_info({:end_press_guard, _ref}, scene), do: {:noreply, scene}

  defp end_press_guard(scene) do
    :ok = release_input(scene)
    {:noreply, assign(scene, press_guard: nil)}
  end

  # Handle capture/release based on menu open/close transitions
  defp handle_input_capture_transition(scene, nil, new_menu) when not is_nil(new_menu) do
    # Menu opened - capture input so clicks go to us, not underlying
    # components, and keys too: while a menu is open it alone has the keyboard,
    # so its Escape closes the menu and nothing else (a host's field being
    # edited under it would otherwise also take that Escape and cancel its edit:
    # Merlinex M-142, F-095), and a letter typed reaches no field hidden by it.
    Logger.debug("🎯 MenuBar: Capturing input for dropdown #{inspect(new_menu)}")
    :ok = capture_input(scene, [:cursor_button, :cursor_pos, :key, :codepoint])
    scene
  end

  defp handle_input_capture_transition(scene, old_menu, nil) when not is_nil(old_menu) do
    # Menu closed - release input capture
    Logger.debug("🎯 MenuBar: Releasing input capture (menu #{inspect(old_menu)} closed)")
    :ok = release_input(scene)
    scene
  end

  defp handle_input_capture_transition(scene, _old, _new) do
    # No transition (both nil or both non-nil) - no change needed
    scene
  end

  defp handle_pressed_input({:key, {:key_esc, 1, _}}, _context, scene) do
    state = scene.assigns.state
    new_state = Reducer.handle_escape(state)

    if new_state != state do
      # Menu closed via Escape - release input capture
      if state.active_menu != nil and new_state.active_menu == nil do
        release_input(scene)
        notify_open_close(scene, state.active_menu, nil)
      end

      graph = OptimizedRenderizer.update_render(scene.assigns.graph, state, new_state)
      scene = scene
      |> assign(state: new_state, graph: graph)
      |> push_graph(graph)
      {:noreply, scene}
    else
      {:noreply, scene}
    end
  end

  # Down/Up, Right/Left and Enter while a menu is open (Merlinex M-461,
  # F-368; `Reducer.handle_key/2`). A held arrow repeats (press 2). The bar
  # holds the keys only while a menu is open, so with none open these never
  # arrive here.
  defp handle_pressed_input({:key, {key, press, _mods}}, _context, scene)
      when key in [:key_down, :key_up, :key_right, :key_left, :key_enter] and press in [1, 2] do
    state = scene.assigns.state
    old_active_menu = state.active_menu

    case Reducer.handle_key(state, key) do
      {:menu_item_clicked, item_id, new_state} ->
        :ok = release_input(scene)
        send_parent_event(scene, {:menu_item_clicked, item_id})
        notify_open_close(scene, old_active_menu, new_state.active_menu)
        {:noreply, put_state(scene, state, new_state)}

      {:noop, ^state} ->
        {:noreply, scene}

      {:noop, new_state} ->
        {:noreply, put_state(scene, state, new_state)}
    end
  end

  # The pointer left a header for something that is not the bar (the host's
  # content, outside the window): clear its highlight (Merlinex M-227, F-167).
  defp handle_pressed_input({:cursor_leave, _coords}, {:menu_header_hit, menu_id}, scene) do
    state = scene.assigns.state
    new_state = Reducer.handle_cursor_leave(state, menu_id)

    if new_state != state do
      graph = OptimizedRenderizer.update_render(scene.assigns.graph, state, new_state)
      {:noreply, scene |> assign(state: new_state, graph: graph) |> push_graph(graph)}
    else
      {:noreply, scene}
    end
  end

  defp handle_pressed_input(_input, _context, scene) do
    {:noreply, scene}
  end

  defp put_state(scene, state, new_state) do
    graph = OptimizedRenderizer.update_render(scene.assigns.graph, state, new_state)

    scene
    |> assign(state: new_state, graph: graph)
    |> push_graph(graph)
  end

  # A host that sets `notify_open_close: true` in the bar's data hears
  # `{:menu_opened, menu_id}` when a menu opens from none and
  # `{:menu_closed, menu_id}` when the last one closes, by any route (Escape,
  # an item, the pointer leaving, a second press on the header,
  # `:close_all_menus`). The header press that opens a menu blurs the host's
  # focused field and the open menu then holds the keyboard, so the host can
  # give the field its keys back on the close (Merlinex M-142, F-095). Opt-in:
  # a host without a catch-all `handle_event/3` would crash on an event it
  # never asked for. Moving from one open menu to another sends nothing.
  defp notify_open_close(scene, old_menu, new_menu) do
    with true <- Map.get(scene.assigns.data, :notify_open_close, false),
         {_, _} = event <- open_close_event(old_menu, new_menu) do
      send_parent_event(scene, event)
    end

    :ok
  end

  @doc false
  def open_close_event(nil, nil), do: nil
  def open_close_event(nil, opened), do: {:menu_opened, opened}
  def open_close_event(closed, nil), do: {:menu_closed, closed}
  def open_close_event(_from_menu, _to_menu), do: nil

  # Helper to register semantic elements for MCP
  defp register_semantic_elements(scene, %State{} = state) do
    viewport = scene.viewport
    scene_name = scene.assigns[:id] || :menu_bar

    # Get offset from frame pin
    {offset_x, offset_y} = state.frame.pin.point

    # Get theme values (with defaults matching optimized_renderizer)
    menu_height = Map.get(state.theme, :menu_height, 40)
    item_height = Map.get(state.theme, :item_height, 30)
    item_width = Map.get(state.theme, :item_width, 150)
    # Dropdown rows are as wide as the drawn dropdown (M-449: fitted to labels)
    dropdown_width = Map.get(state.theme, :sub_menu_width, 150)
    dropdown_padding = Map.get(state.theme, :padding, 5)

    # Only register if semantic tables are available
    unless viewport.semantic_table && viewport.semantic_enabled do
      :ok
    else
      # Register each menu header button as a clickable semantic element
      state.menu_map
      |> Enum.with_index()
      |> Enum.each(fn {{menu_id, {label, items}}, index} ->
        # Calculate bounds for this menu header
        local_x = index * item_width
        local_y = 0

        # Create semantic ID like "menu_file" for the menu header
        menu_label = label |> String.downcase() |> String.replace(" ", "_")
        semantic_id = String.to_atom("menu_#{menu_label}")

        # Register the menu header button
        register_button(viewport, scene_name, semantic_id, label,
          offset_x + local_x, offset_y + local_y, item_width, menu_height)

        # Also register menu items (for when dropdown is open)
        # Dropdown is translated to y = menu_height, items start at padding
        items
        |> Enum.with_index()
        |> Enum.each(fn {item, item_index} ->
          # Item y position: menu_height + padding + (index * item_height)
          item_y = offset_y + menu_height + dropdown_padding + (item_index * item_height)

          case item do
            {item_id, item_label} when is_binary(item_id) and is_binary(item_label) ->
              register_menu_item(viewport, scene_name, item_id, item_label, menu_label,
                offset_x + local_x, item_y, dropdown_width, item_height)

            {item_id, item_label, :disabled} when is_binary(item_id) and is_binary(item_label) ->
              register_menu_item(viewport, scene_name, item_id, item_label, menu_label,
                offset_x + local_x, item_y, dropdown_width, item_height, false)

            {item_id, item_label, _action} when is_binary(item_id) and is_binary(item_label) ->
              register_menu_item(viewport, scene_name, item_id, item_label, menu_label,
                offset_x + local_x, item_y, dropdown_width, item_height)

            {:sub_menu, _sub_label, _sub_items} ->
              # TODO: Register sub-menu items recursively
              :ok

            _ ->
              :ok
          end
        end)
      end)

      Logger.debug("✅ MenuBar semantic registration complete")
      :ok
    end
  end

  defp register_button(viewport, scene_name, id, label, x, y, w, h) do
    entry = %Scenic.Semantic.Compiler.Entry{
      id: id,
      type: :button,
      module: nil,
      parent_id: nil,
      children: [],
      local_bounds: %{left: x, top: y, width: w, height: h},
      screen_bounds: %{left: x, top: y, width: w, height: h},
      clickable: true,
      focusable: false,
      label: label,
      role: :button,
      value: nil,
      hidden: false,
      z_index: 0
    }
    :ets.insert(viewport.semantic_table, {{scene_name, id}, entry})
    :ets.insert(viewport.semantic_index, {id, {scene_name, id}})
  end

  # `clickable` is false for a disabled item (`{id, label, :disabled}`).
  defp register_menu_item(viewport, scene_name, item_id, item_label, menu_label, x, y, w, h, clickable \\ true) do
    # Create semantic ID like "menu_file_new_tidbit"
    semantic_id = String.to_atom("menu_#{menu_label}_#{item_id}")

    entry = %Scenic.Semantic.Compiler.Entry{
      id: semantic_id,
      type: :menuitem,
      module: nil,
      parent_id: nil,
      children: [],
      local_bounds: %{left: x, top: y, width: w, height: h},
      screen_bounds: %{left: x, top: y, width: w, height: h},
      clickable: clickable,
      focusable: false,
      label: item_label,
      role: :menuitem,
      value: nil,
      hidden: false,
      z_index: 1
    }
    :ets.insert(viewport.semantic_table, {{scene_name, semantic_id}, entry})
    :ets.insert(viewport.semantic_index, {semantic_id, {scene_name, semantic_id}})
  end

  # Remove handle_cast - we're using handle_put for state updates now
end
