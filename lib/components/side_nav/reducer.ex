defmodule ScenicWidgets.SideNav.Reducer do
  @moduledoc """
  State reduction logic for the SideNav component.
  Handles all user input and state transitions following HexDocs behavior:

  - Click chevron: toggle expand/collapse
  - Click text: emit navigation event (no expand/collapse)
  - Keyboard navigation: Up/Down/Left/Right/Enter
  - Auto-scroll to keep focused item visible

  Uses Widgex.Scrollable for scroll handling.
  """

  use Widgex.Scrollable, direction: :vertical

  alias ScenicWidgets.SideNav.{State, Item}
  alias Widgex.Scroll.ScrollReducer

  @doc """
  Handle mouse click input.
  Returns {:navigate, item_id, new_state} or {:noop, new_state}
  """
  def handle_click(%State{} = state, coords) do
    case State.hit_test(state, coords) do
      {item_id, :chevron} ->
        # Chevron clicked - toggle expansion
        new_state = State.toggle_expanded(state, item_id)
        {:noop, new_state}

      {item_id, :text} ->
        # Text clicked - set active and emit navigation event
        new_state = state
        |> State.set_active(item_id)
        |> State.set_focused(item_id)

        {:navigate, item_id, new_state}

      nil ->
        # Click outside any item
        {:noop, state}
    end
  end

  @doc """
  Handle cursor position for hover effects.
  Returns updated state with hover information.
  """
  def handle_cursor_pos(%State{} = state, coords) do
    # For now, just store which item is hovered
    # The renderizer will use this for hover highlighting
    case State.hit_test(state, coords) do
      {item_id, _region} ->
        Map.put(state, :hovered_id, item_id)

      nil ->
        Map.put(state, :hovered_id, nil)
    end
  end

  @doc """
  Handle Down arrow key - move focus to next visible item.
  """
  def handle_key_down(%State{} = state) do
    current = state.focused_id || state.active_id

    if current do
      case State.next_item(state, current) do
        nil -> state  # Already at last item
        next_id ->
          new_state = State.set_focused(state, next_id)
          auto_scroll_to_item(new_state, next_id)
      end
    else
      # No focus yet, focus first visible item
      case State.visible_items(state) |> List.first() do
        nil -> state
        first_id ->
          State.set_focused(state, first_id)
      end
    end
  end

  @doc """
  Handle Up arrow key - move focus to previous visible item.
  """
  def handle_key_up(%State{} = state) do
    current = state.focused_id || state.active_id

    if current do
      case State.prev_item(state, current) do
        nil -> state  # Already at first item
        prev_id ->
          new_state = State.set_focused(state, prev_id)
          auto_scroll_to_item(new_state, prev_id)
      end
    else
      # No focus yet, focus first visible item
      case State.visible_items(state) |> List.first() do
        nil -> state
        first_id ->
          State.set_focused(state, first_id)
      end
    end
  end

  @doc """
  Handle Right arrow key:
  - If focused item is collapsed with children: expand it
  - If focused item is expanded with children: move to first child
  - Otherwise: no-op
  """
  def handle_key_right(%State{} = state) do
    current = state.focused_id || state.active_id

    if current do
      item = Item.find_by_id(state.tree, current)

      if Item.has_children?(item) do
        if MapSet.member?(state.expanded, current) do
          # Already expanded, move to first child
          children = Item.get_children(item)
          if length(children) > 0 do
            first_child_id = Item.get_id(List.first(children))
            new_state = State.set_focused(state, first_child_id)
            auto_scroll_to_item(new_state, first_child_id)
          else
            state
          end
        else
          # Collapsed, expand it
          State.expand(state, current)
        end
      else
        # No children, no-op
        state
      end
    else
      state
    end
  end

  @doc """
  The `{:sidebar, :expand | :collapse, id}` events a host is owed for the
  groups whose fold changed between two states: one per group, expands first.
  A click on a chevron sends these itself; a key (Left, Right) changes the
  fold through `handle_key_left/1` or `handle_key_right/1`, and the component
  sends what this returns, so a host that keeps its own copy of the folds
  hears about a key fold the same way as a click.
  """
  def expansion_events(%State{expanded: before}, %State{expanded: now}) do
    expanded = now |> MapSet.difference(before) |> Enum.sort()
    collapsed = before |> MapSet.difference(now) |> Enum.sort()

    Enum.map(expanded, &{:sidebar, :expand, &1}) ++
      Enum.map(collapsed, &{:sidebar, :collapse, &1})
  end

  @doc """
  Handle Left arrow key:
  - If focused item is expanded: collapse it
  - If focused item is collapsed or has no children: move to parent
  """
  def handle_key_left(%State{} = state) do
    current = state.focused_id || state.active_id

    if current do
      item = Item.find_by_id(state.tree, current)

      if Item.has_children?(item) && MapSet.member?(state.expanded, current) do
        # Expanded with children, collapse it
        State.collapse(state, current)
      else
        # Move to parent
        case find_parent(state.tree, current) do
          nil -> state  # Already at root level
          parent_id ->
            new_state = State.set_focused(state, parent_id)
            auto_scroll_to_item(new_state, parent_id)
        end
      end
    else
      state
    end
  end

  @doc """
  Handle Enter key - emit navigation event for focused item.
  Returns {:navigate, item_id, new_state}
  """
  def handle_key_enter(%State{} = state) do
    current = state.focused_id || state.active_id

    if current do
      # Enter on a row is a plain click on it: the row becomes the
      # selection as well as the active row. A group's click selects it and
      # leaves the active row to the host, so Enter on a group does too, or
      # a later click on another row leaves two rows looking current
      # (Merlinex M-223, F-164). The host's own toggle or put follows the
      # :navigate event.
      new_state =
        case Item.find_by_id(state.tree, current) do
          %Item{type: :group} -> State.select(state, current)
          _ -> state |> State.select(current) |> State.set_active(current)
        end

      {:navigate, current, new_state}
    else
      {:noop, state}
    end
  end

  @doc """
  Handle Home key - jump to first visible item.
  """
  def handle_key_home(%State{} = state) do
    case State.visible_items(state) |> List.first() do
      nil -> state
      first_id ->
        new_state = State.set_focused(state, first_id)
        auto_scroll_to_item(new_state, first_id)
    end
  end

  @doc """
  Handle End key - jump to last visible item.
  """
  def handle_key_end(%State{} = state) do
    case State.visible_items(state) |> List.last() do
      nil -> state
      last_id ->
        new_state = State.set_focused(state, last_id)
        auto_scroll_to_item(new_state, last_id)
    end
  end

  @doc """
  Handle PageDown - move focus a frame's worth of rows down (one row less,
  so the row it leaves stays in view), stopping at the last row.
  """
  def handle_key_page_down(%State{} = state), do: page_focus(state, 1)

  @doc """
  Handle PageUp - move focus a frame's worth of rows up, stopping at the
  first row.
  """
  def handle_key_page_up(%State{} = state), do: page_focus(state, -1)

  defp page_focus(%State{} = state, direction) do
    visible = State.visible_items(state)

    case {state.focused_id || state.active_id, visible} do
      {_current, []} ->
        state

      {nil, [first_id | _]} ->
        State.set_focused(state, first_id)

      {current, visible} ->
        # A focus inside a folded group is not a row: as Down/Up, no move.
        case Enum.find_index(visible, &(&1 == current)) do
          nil ->
            state

          index ->
            target_index = (index + direction * page_rows(state)) |> max(0) |> min(length(visible) - 1)
            target_id = Enum.at(visible, target_index)
            new_state = State.set_focused(state, target_id)
            auto_scroll_to_item(new_state, target_id)
        end
    end
  end

  defp page_rows(%State{frame: frame, theme: theme}),
    do: max(div(trunc(frame.size.height), theme.item_height) - 1, 1)

  @doc """
  Handle Escape key - clear the focused row. With no row focused, a nav
  built with `escape_releases_keys: true` lets go of the keys instead
  (`focused: false`): the first Escape after a row click clears the row,
  the second hands the keyboard back to the host's other panes, and
  counts in `escape_releases` (a host's way to know that Escape was spent).
  """
  def handle_key_escape(%State{focused_id: nil, escape_releases_keys: true} = state) do
    %{state | focused: false, escape_releases: state.escape_releases + 1}
  end

  def handle_key_escape(%State{} = state) do
    State.set_focused(state, nil)
  end

  @doc """
  Handle scroll wheel input.
  Accepts either {dx, dy} or {{dx, dy}, coords} format.
  Returns {:scroll_changed, new_state} or {:noop, state}
  """
  # The pointer does not reach the nav (a host's modal over it): the wheel
  # moves nothing.
  def handle_scroll_input(%State{pointer?: false} = state, _payload), do: {:noop, state}

  def handle_scroll_input(%State{} = state, {{dx, dy}, _coords}) do
    # Full scroll event with coords - extract delta
    do_scroll(state, dx, dy)
  end

  def handle_scroll_input(%State{} = state, {dx, dy}) do
    # Just the delta tuple
    do_scroll(state, dx, dy)
  end

  def handle_scroll_input(%State{} = state, {dx, dy, _x, _y}) do
    # Alternative format from some Scenic drivers
    do_scroll(state, dx, dy)
  end

  # Both axes. The sidebar is created with direction: :both — file trees run
  # off the right edge at depth as readily as they run off the bottom — but
  # dx used to be discarded here, so horizontal scrolling could never happen
  # no matter what the scroll state allowed.
  defp do_scroll(%State{} = state, dx, dy) when is_number(dx) and is_number(dy) do
    # Negate for natural scrolling (scroll down/right = content moves up/left)
    new_scroll = handle_scroll_2d(state.scroll, -dx, -dy)

    if scroll_changed?(state.scroll, new_scroll) do
      {:scroll_changed, %{state | scroll: new_scroll}}
    else
      {:noop, state}
    end
  end

  @doc """
  Scroll by an exact pixel amount; positive `dy` moves the view down.

  Distinct from `handle_scroll_input/2`, which multiplies the delta by
  `scroll_speed` — the right feel for a notched wheel, and far too coarse for
  the steady glide an edge-of-pane drag wants.

  Returns `{:scroll_changed, new_state}` or `{:noop, state}`, so a caller at the
  end of the content can tell it has stopped moving.
  """
  def drag_scroll(%State{} = state, dy) when is_number(dy) do
    new_scroll =
      state.scroll
      |> ScrollReducer.scroll_by(0, dy)
      |> show_scrollbars()

    if scroll_changed?(state.scroll, new_scroll) do
      {:scroll_changed, %{state | scroll: new_scroll}}
    else
      {:noop, state}
    end
  end

  # Inline rename — the edit primitives of a single-line text field.
  #
  # These are here, pure, rather than inline in the input handlers, because
  # caret arithmetic is the part of a text input that is worth testing without
  # a viewport: quillex's test/side_nav/rename_editing_test.exs drives them
  # directly (contrib's own suite cannot build without cairo headers).
  #
  # The caret is a grapheme index into rename_value, so it is safe against
  # multi-byte names and always in 0..String.length(rename_value).

  @doc """
  Begin renaming `item_id`, seeded with its basename and the caret at the end.

  The name is the starting text, not a placeholder: it is there to be edited.
  """
  def start_rename(%State{} = state, item_id) do
    name = Path.basename(item_id)
    %{state | renaming_id: item_id, rename_value: name, rename_caret: String.length(name)}
  end

  @doc """
  Insert `text` at the caret and leave the caret after what was inserted.
  """
  def rename_insert(%State{rename_value: value, rename_caret: caret} = state, text)
      when is_binary(text) do
    {before_caret, after_caret} = split_rename(value, caret)

    %{
      state
      | rename_value: before_caret <> text <> after_caret,
        rename_caret: caret + String.length(text)
    }
  end

  @doc """
  Delete the grapheme before the caret. At the start of the name, a no-op.
  """
  def rename_backspace(%State{rename_caret: 0} = state), do: state

  def rename_backspace(%State{rename_value: value, rename_caret: caret} = state) do
    {before_caret, after_caret} = split_rename(value, caret)

    %{
      state
      | rename_value: String.slice(before_caret, 0, caret - 1) <> after_caret,
        rename_caret: caret - 1
    }
  end

  @doc """
  Delete the grapheme at the caret. At the end of the name, a no-op.
  """
  def rename_delete(%State{rename_value: value, rename_caret: caret} = state) do
    {before_caret, after_caret} = split_rename(value, caret)
    %{state | rename_value: before_caret <> String.slice(after_caret, 1..-1//1)}
  end

  @doc "Move the caret one grapheme left, stopping at the start of the name."
  def rename_caret_left(%State{rename_caret: caret} = state),
    do: %{state | rename_caret: max(caret - 1, 0)}

  @doc "Move the caret one grapheme right, stopping at the end of the name."
  def rename_caret_right(%State{rename_value: value, rename_caret: caret} = state),
    do: %{state | rename_caret: min(caret + 1, String.length(value))}

  @doc "Move the caret to the start of the name."
  def rename_caret_home(%State{} = state), do: %{state | rename_caret: 0}

  @doc "Move the caret to the end of the name."
  def rename_caret_end(%State{rename_value: value} = state),
    do: %{state | rename_caret: String.length(value)}

  defp split_rename(value, caret) do
    {String.slice(value, 0, caret), String.slice(value, caret..-1//1)}
  end

  # Private helpers

  defp auto_scroll_to_item(%State{} = state, item_id) do
    case Map.get(state.item_bounds, item_id) do
      nil ->
        state

      bounds ->
        # Bring the row into view vertically; sideways, only its indent's
        # start. `bounds.width` is a fixed 280 less the indent, wider than
        # most frames, so asking for all of it scrolled a 220-px sidebar 64 px
        # left on a Down that needed no scroll at all (M-92).
        rect = {bounds.x, bounds.y, 1, bounds.height}
        new_scroll = scroll_to_show(state.scroll, rect, 4)
        %{state | scroll: new_scroll}
    end
  end

  defp find_parent(tree, target_id) do
    do_find_parent(tree, target_id, nil)
  end

  defp do_find_parent([], _target_id, _parent_id), do: nil

  defp do_find_parent([item | rest], target_id, parent_id) do
    item_id = Item.get_id(item)

    if Item.has_children?(item) do
      # Check if target is a direct child
      child_ids = Enum.map(Item.get_children(item), &Item.get_id/1)

      if Enum.member?(child_ids, target_id) do
        item_id
      else
        # Search in children recursively
        case do_find_parent(Item.get_children(item), target_id, item_id) do
          nil -> do_find_parent(rest, target_id, parent_id)
          found -> found
        end
      end
    else
      do_find_parent(rest, target_id, parent_id)
    end
  end
end
