defmodule ScenicWidgets.ListSelectorDialog do
  @moduledoc """
  A modal dialog component for selecting an item from a scrollable list.

  This is a reusable component that displays a centered modal dialog with:
  - A title and subtitle
  - A scrollable list of items with name and description
  - Cancel and confirm buttons
  - Keyboard navigation (arrows, Enter, Escape)
  - Double-click to confirm

  ## Usage

      Scenic.Scene.child_spec({
        ScenicWidgets.ListSelectorDialog,
        %{
          id: :my_selector,
          frame: frame,
          title: "Select File",
          subtitle: "Choose a file to open:",
          items: [
            %{name: "file1.txt", description: "/path/to/file1.txt"},
            %{name: "file2.txt", description: "/path/to/file2.txt"}
          ],
          confirm_label: "Open",
          cancel_label: "Cancel"
        }
      })

  ## Events sent to parent

  - `{:list_selector_confirmed, id, selected_item}` - When user confirms selection
  - `{:list_selector_cancelled, id}` - When user cancels (Escape, Cancel button, or click outside)

  With `checkable: true` a click on a row, Enter or Space ticks or unticks it and
  the dialog stays open:

  - `{:list_selector_toggled, id, item}` - the item as it now is (its
    `:checked_key` flipped). The host does the work and may push the items
    back, re-read, with `Scenic.Scene.put_child(host, id, %{items: items})`
    (`handle_put/2` keeps the selection and scroll).
  - `{:list_selector_done, id}` - the Confirm button.

  With `read_only: true` the list is a table to read: rows are never chosen
  or lit, Up/Down/PageUp/PageDown/Home/End scroll it, and the Confirm button
  or Enter closes it at any time:
  - `{:list_selector_done, id}` - the Confirm button or Enter.

  ## Options

  - `:id` - Component identifier (default: `:list_selector_dialog`)
  - `:frame` - Widgex.Frame or map with `:size` (required)
  - `:title` - Dialog title (default: "Select Item")
  - `:subtitle` - Subtitle text (default: "Choose an item from the list:")
  - `:items` - List of items to display (default: [])
  - `:empty_label` - Line drawn inside the list box while there are no items
    (default: nil, nothing drawn)
  - `:item_key` - Key to use for item display name (default: `:name`)
  - `:item_description_key` - Key for item description (default: `:description`)
  - `:confirm_label` - Confirm button label (default: "OK")
  - `:cancel_label` - Cancel button label (default: "Cancel"); `false` draws
    no Cancel button (Escape and a press outside still cancel)
  - `:theme` - Map of theme color overrides
  - `:dimensions` - Map of dimension overrides
  - `:double_click_ms` - Double-click threshold in ms (default: 400)
  - `:checkable` - Tick boxes; click/Enter/Space toggles a row (default: false)
  - `:checked_key` - Key of an item's ticked flag (default: `:checked`)
  - `:item_id_key` - Key naming an item for good (e.g. `:uuid`): new items
    from the host keep the highlight on that item, not on its old row (Merlinex F-497)
  - `:ignore_outside_press_ms` - Ignore a press outside the dialog within this
    many ms of its opening (default: 0): the second press of a double-click
    on the button that opened it
  - `:read_only` - A table, not a picker (default: false; see above)
  """

  use Scenic.Component
  require Logger

  alias ScenicWidgets.ListSelectorDialog.{State, Renderer}

  # ─────────────────────────────────────────────────────────────
  # Scenic Component Callbacks
  # ─────────────────────────────────────────────────────────────

  @doc """
  Adds a ListSelectorDialog to a graph.
  """
  def add_to_graph(graph, data, opts \\ []) do
    super(graph, data, opts)
  end

  @doc false
  def validate(%{frame: frame} = data) when is_map(frame) do
    {:ok, data}
  end

  def validate(data) do
    {:error, "ListSelectorDialog requires :frame, got: #{inspect(data)}"}
  end

  @impl Scenic.Component
  def init(scene, data, opts) do
    id = opts[:id] || data[:id] || :list_selector_dialog

    state = State.new(Map.merge(data, %{id: id}))
    graph = Renderer.render(state)

    scene =
      scene
      |> assign(id: id, state: state, graph: graph)
      |> push_graph(graph)

    request_input(scene, [:cursor_button, :cursor_pos, :key, :cursor_scroll])

    {:ok, scene}
  end

  # New items from the host: `Scenic.Scene.put_child(host, id, %{items: …})`
  # (handle_put; `%{frame: …}` alone recentres it), or the host's graph
  # pushed again with new data (handle_update, which also brings the host's frame: a resized window
  # centres the dialog again, Merlinex M-579). Either keeps the selection
  # and the scroll.
  @impl Scenic.Scene
  def handle_put(%{items: items}, scene) do
    {:noreply, update_and_render(scene, State.put_items(scene.assigns.state, items))}
  end

  # Only a new frame (the host's window was resized), by `put_child`: centre
  # the dialog in it and keep the rows, the selection and the scroll.
  def handle_put(%{frame: frame}, scene) do
    {:noreply, update_and_render(scene, State.put_frame(scene.assigns.state, frame))}
  end

  @impl Scenic.Scene
  def handle_update(%{frame: frame, items: items}, _opts, scene) do
    state =
      scene.assigns.state
      |> State.put_frame(frame)
      |> State.put_items(items)

    {:noreply, update_and_render(scene, state)}
  end

  # ─────────────────────────────────────────────────────────────
  # Keyboard Input
  # ─────────────────────────────────────────────────────────────

  @impl Scenic.Component
  def handle_input({:key, {:key_esc, 1, _}}, _context, scene) do
    emit_cancel(scene)
    {:noreply, scene}
  end

  # A read-only list: Enter closes it, and the list keys scroll it
  def handle_input({:key, {:key_enter, 1, _}}, _context, %{assigns: %{state: %State{read_only: true}}} = scene) do
    send_parent_event(scene, {:list_selector_done, scene.assigns.id})
    {:noreply, scene}
  end

  def handle_input({:key, {key, 1, _}}, _context, %{assigns: %{state: %State{read_only: true} = state}} = scene) do
    new_state = State.read_only_key(state, key)

    if new_state != state do
      {:noreply, update_and_render(scene, new_state)}
    else
      {:noreply, scene}
    end
  end

  # Enter or Space ticks or unticks the selected row of a checkable list
  # (Space is the usual key for a tick box)
  def handle_input({:key, {key, 1, _}}, _context, %{assigns: %{state: %State{checkable: true, selected_index: idx}}} = scene)
      when key in [:key_enter, :key_space] and is_integer(idx) do
    {:noreply, toggle(scene, idx)}
  end

  def handle_input({:key, {:key_enter, 1, _}}, _context, scene) do
    state = scene.assigns.state
    if item = State.selected_item(state) do
      emit_confirm(scene, item)
    end
    {:noreply, scene}
  end

  def handle_input({:key, {:key_up, 1, _}}, _context, scene) do
    state = State.select_previous(scene.assigns.state)
    {:noreply, update_and_render(scene, state)}
  end

  def handle_input({:key, {:key_down, 1, _}}, _context, scene) do
    state = State.select_next(scene.assigns.state)
    {:noreply, update_and_render(scene, state)}
  end

  # Home, End, PageUp and PageDown walk a long list as the sidebar's SideNav
  # does (Merlinex M-242, F-178).
  @page_keys %{
    key_home: :select_first,
    key_end: :select_last,
    key_pageup: :select_page_up,
    key_pagedown: :select_page_down
  }

  def handle_input({:key, {key, 1, _}}, _context, scene) when is_map_key(@page_keys, key) do
    state = apply(State, Map.fetch!(@page_keys, key), [scene.assigns.state])
    {:noreply, update_and_render(scene, state)}
  end

  # ─────────────────────────────────────────────────────────────
  # Mouse Input
  # ─────────────────────────────────────────────────────────────

  def handle_input({:cursor_button, {:btn_left, 1, _, coords}}, _context, scene) do
    state = scene.assigns.state
    {x, y} = coords

    local_x = x - state.dialog_x
    local_y = y - state.dialog_y

    {cancel_x, cancel_y, btn_w, btn_h} = State.cancel_button_bounds(state)
    {confirm_x, confirm_y, _, _} = State.confirm_button_bounds(state)

    cond do
      # Cancel button
      State.cancel_button?(state) and State.in_rect?(local_x, local_y, cancel_x, cancel_y, btn_w, btn_h) ->
        emit_cancel(scene)
        {:noreply, scene}

      # Confirm button of a checkable or read-only list: nothing to choose
      (state.checkable or state.read_only) and State.in_rect?(local_x, local_y, confirm_x, confirm_y, btn_w, btn_h) ->
        send_parent_event(scene, {:list_selector_done, scene.assigns.id})
        {:noreply, scene}

      # Confirm button
      State.in_rect?(local_x, local_y, confirm_x, confirm_y, btn_w, btn_h) ->
        if item = State.selected_item(state) do
          emit_confirm(scene, item)
        end
        {:noreply, scene}

      # The scrollbar: the thumb is held for a drag, the track pages; it
      # never ticks the row level with it (Merlinex M-361)
      State.on_scrollbar?(state, local_x, local_y) ->
        {:noreply, update_and_render(scene, State.press_scrollbar(state, local_y))}

      # Click on the list (its drawn rect: a press beside the dialog level
      # with the list is outside, and ticked a row before Merlinex M-352)
      State.in_list?(state, coords) ->
        handle_list_click(scene, state, local_y)

      # A later press of the double- (or triple-) click that opened the dialog
      not State.in_dialog?(state, local_x, local_y) and
          State.outside_press_ignored?(state, System.monotonic_time(:millisecond)) ->
        state = State.ignore_outside_press(state, System.monotonic_time(:millisecond))
        {:noreply, assign(scene, state: state)}

      # Click outside dialog = cancel
      not State.in_dialog?(state, local_x, local_y) ->
        emit_cancel(scene)
        {:noreply, scene}

      true ->
        {:noreply, scene}
    end
  end

  def handle_input({:cursor_button, {:btn_left, 0, _, _}}, _context, %{assigns: %{state: %State{thumb_drag: {_, _}} = state}} = scene) do
    {:noreply, update_and_render(scene, State.release_thumb(state))}
  end

  # With the thumb held, the pointer drags it (and the list) wherever it goes
  def handle_input({:cursor_pos, {_x, y}}, _context, %{assigns: %{state: %State{thumb_drag: {_, _}} = state}} = scene) do
    new_state = State.drag_thumb(state, y - state.dialog_y)

    if new_state.scroll_offset != state.scroll_offset do
      {:noreply, update_and_render(scene, new_state)}
    else
      {:noreply, scene}
    end
  end

  def handle_input({:cursor_pos, coords}, _context, scene) do
    state = scene.assigns.state
    hover_index = State.hover_at(state, coords)

    if hover_index != state.hover_index do
      state = State.set_hover(state, hover_index)
      {:noreply, update_and_render(scene, state)}
    else
      {:noreply, scene}
    end
  end

  # The wheel scrolls the list only with the pointer over it, and the hover
  # follows the row now under the pointer (State.wheel/3).
  def handle_input({:cursor_scroll, {{_dx, dy}, pos}}, _context, scene) do
    state = scene.assigns.state
    new_state = State.wheel(state, pos, dy)

    if new_state != state do
      {:noreply, update_and_render(scene, new_state)}
    else
      {:noreply, scene}
    end
  end

  def handle_input(_input, _context, scene), do: {:noreply, scene}

  # ─────────────────────────────────────────────────────────────
  # Private Helpers
  # ─────────────────────────────────────────────────────────────

  # A row of a read-only list takes no press
  defp handle_list_click(scene, %State{read_only: true}, _local_y), do: {:noreply, scene}

  defp handle_list_click(scene, %State{checkable: true} = state, local_y) do
    clicked_idx = State.index_at_position(state, local_y)

    if clicked_idx >= 0 and clicked_idx < length(state.items) do
      {:noreply, toggle(scene, clicked_idx)}
    else
      {:noreply, scene}
    end
  end

  defp handle_list_click(scene, state, local_y) do
    clicked_idx = State.index_at_position(state, local_y)

    if clicked_idx >= 0 and clicked_idx < length(state.items) do
      {is_double_click, new_state} = State.record_click(state, clicked_idx)

      if is_double_click do
        item = Enum.at(state.items, clicked_idx)
        emit_confirm(scene, item)
        {:noreply, scene}
      else
        {:noreply, update_and_render(scene, new_state)}
      end
    else
      {:noreply, scene}
    end
  end

  defp toggle(scene, index) do
    {item, state} = State.toggle(scene.assigns.state, index)
    send_parent_event(scene, {:list_selector_toggled, scene.assigns.id, item})
    update_and_render(scene, state)
  end

  defp update_and_render(scene, state) do
    graph = Renderer.render(state)
    scene
    |> assign(state: state, graph: graph)
    |> push_graph(graph)
  end

  defp emit_confirm(scene, item) do
    id = scene.assigns.id
    send_parent_event(scene, {:list_selector_confirmed, id, item})
  end

  defp emit_cancel(scene) do
    id = scene.assigns.id
    send_parent_event(scene, {:list_selector_cancelled, id})
  end
end
