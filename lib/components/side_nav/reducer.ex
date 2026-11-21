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

  # The rename box has a selection when its anchor is set and is not the caret.
  defguardp is_rename_selection(state)
            when is_integer(:erlang.map_get(:rename_anchor, state)) and
                   :erlang.map_get(:rename_anchor, state) !=
                     :erlang.map_get(:rename_caret, state)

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
        new_state =
          state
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
        # Already at last item
        nil ->
          state

        next_id ->
          new_state = State.set_focused(state, next_id)
          auto_scroll_to_item(new_state, next_id)
      end
    else
      # No focus yet, focus first visible item
      case State.visible_items(state) |> List.first() do
        nil ->
          state

        first_id ->
          State.set_focused(state, first_id)
      end
    end
  end

  @doc """
  Down / Up with modifiers: Shift extends the selection from its anchor to the
  newly focused row, as Shift+click does (B-148).
  """
  def handle_key_down(%State{} = state, mods) do
    state |> handle_key_down() |> extend_selection(mods)
  end

  def handle_key_up(%State{} = state, mods) do
    state |> handle_key_up() |> extend_selection(mods)
  end

  defp extend_selection(%State{focused_id: nil} = state, _mods), do: state

  defp extend_selection(%State{} = state, mods) do
    if :shift in mods, do: State.select(state, state.focused_id, [:shift]), else: state
  end

  @doc """
  Handle Up arrow key - move focus to previous visible item.
  """
  def handle_key_up(%State{} = state) do
    current = state.focused_id || state.active_id

    if current do
      case State.prev_item(state, current) do
        # Already at first item
        nil ->
          state

        prev_id ->
          new_state = State.set_focused(state, prev_id)
          auto_scroll_to_item(new_state, prev_id)
      end
    else
      # No focus yet, focus first visible item
      case State.visible_items(state) |> List.first() do
        nil ->
          state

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
          # Already at root level
          nil ->
            state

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
      new_state = State.set_active(state, current)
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
      nil ->
        state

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
      nil ->
        state

      last_id ->
        new_state = State.set_focused(state, last_id)
        auto_scroll_to_item(new_state, last_id)
    end
  end

  @doc """
  Handle PageDown - move focus a page of rows down, stopping at the last row.
  """
  def handle_key_page_down(%State{} = state) do
    move_focus_by(state, page_rows(state))
  end

  @doc """
  Handle PageUp - move focus a page of rows up, stopping at the first row.
  """
  def handle_key_page_up(%State{} = state) do
    move_focus_by(state, -page_rows(state))
  end

  # A page keeps one row of context, as an editor's PageDown does.
  defp page_rows(%State{} = state) do
    max(1, trunc(state.scroll.viewport_height / state.theme.item_height) - 1)
  end

  defp move_focus_by(%State{} = state, delta) do
    case State.visible_items(state) do
      [] ->
        state

      ids ->
        target =
          case Enum.find_index(ids, &(&1 == (state.focused_id || state.active_id))) do
            # No focus yet: start from the top, as Down does.
            nil -> List.first(ids)
            index -> Enum.at(ids, min(max(index + delta, 0), length(ids) - 1))
          end

        state |> State.set_focused(target) |> auto_scroll_to_item(target)
    end
  end

  @doc """
  Handle Escape key - clear focus.
  """
  def handle_key_escape(%State{} = state) do
    State.set_focused(state, nil)
  end

  @doc """
  Handle scroll wheel input.
  Accepts either {dx, dy} or {{dx, dy}, coords} format.
  Returns {:scroll_changed, new_state} or {:noop, state}
  """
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

    %{
      state
      | renaming_id: item_id,
        rename_value: name,
        rename_caret: String.length(name),
        rename_anchor: nil
    }
  end

  @doc """
  Scroll the tree sideways, if need be, so the label of the row being renamed
  is in the pane with room for its box. A long name further down can have the
  tree scrolled so far right that the label, and the box drawn over it, were
  off the pane's left edge, and the new name was typed blind; a row deep
  enough started its box past half the pane (QA B-378). Like VS Code, the
  label is brought to where a top-level name sits.
  """
  def show_rename_label(%State{scroll: scroll, theme: theme} = state, item_id) do
    %{depth: depth} = Map.fetch!(state.item_bounds, item_id)
    left = theme.padding_left + depth * theme.indent + theme.chevron_size + theme.chevron_margin
    shown_at = left - scroll.offset_x

    if shown_at >= 0 and shown_at <= state.frame.size.width / 2 do
      state
    else
      %{state | scroll: ScrollReducer.scroll_to(scroll, depth * theme.indent, scroll.offset_y)}
    end
  end

  @doc """
  Select the whole name (Ctrl+A), so the next edit replaces it.

  The selection runs from the anchor to the caret; any edit consumes it and
  any caret move drops it. An empty name has nothing to select.
  """
  def rename_select_all(%State{rename_value: ""} = state), do: %{state | rename_anchor: nil}

  def rename_select_all(%State{rename_value: value} = state),
    do: %{state | rename_anchor: 0, rename_caret: String.length(value)}

  @doc """
  Select the word around grapheme `index` (a double-click), by the one-line
  TextField's double-click rule: a run of word characters (`\\w`), so in
  `notes.txt` it is `notes`. The caret goes to the word's start, as the
  TextField's does. Off a word (a space, past the end) the caret just moves
  there (QA B-203).
  """
  def rename_select_word(%State{rename_value: value} = state, index) do
    graphemes = String.graphemes(value)
    word? = &(is_binary(&1) and Regex.match?(~r/\w/u, &1))

    at =
      cond do
        word?.(Enum.at(graphemes, index)) -> index
        index > 0 and word?.(Enum.at(graphemes, index - 1)) -> index - 1
        true -> nil
      end

    if at do
      from = rename_skip_left(at, graphemes, word?)
      to = rename_skip_right(at, graphemes, word?)
      %{state | rename_anchor: to, rename_caret: from}
    else
      rename_move(state, {:at, index})
    end
  end

  @doc """
  Insert `text` at the caret and leave the caret after what was inserted.
  A selection is replaced by `text`.
  """
  def rename_insert(%State{} = state, text) when is_binary(text) do
    %State{rename_value: value, rename_caret: caret} = state = delete_rename_selection(state)
    {before_caret, after_caret} = split_rename(value, caret)

    %{
      state
      | rename_value: before_caret <> text <> after_caret,
        rename_caret: caret + String.length(text)
    }
  end

  @doc """
  Delete the grapheme before the caret. At the start of the name, a no-op.
  A selection is deleted instead.
  """
  def rename_backspace(%State{} = state) when is_rename_selection(state),
    do: delete_rename_selection(state)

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
  A selection is deleted instead.
  """
  def rename_delete(%State{} = state) when is_rename_selection(state),
    do: delete_rename_selection(state)

  def rename_delete(%State{rename_value: value, rename_caret: caret} = state) do
    {before_caret, after_caret} = split_rename(value, caret)
    %{state | rename_value: before_caret <> String.slice(after_caret, 1..-1//1)}
  end

  @doc """
  Delete the word before (`:word_left`, Ctrl+Backspace) or after
  (`:word_right`, Ctrl+Delete) the caret, by the same word rule as Ctrl+← / →.
  A selection is deleted instead.
  """
  def rename_delete_word(%State{} = state, _motion) when is_rename_selection(state),
    do: delete_rename_selection(state)

  def rename_delete_word(%State{} = state, motion) when motion in [:word_left, :word_right] do
    case rename_select_to(state, motion) do
      selected when is_rename_selection(selected) -> delete_rename_selection(selected)
      _at_the_edge -> state
    end
  end

  @doc """
  Move the caret one grapheme left, stopping at the start of the name.
  With a selection, the caret goes to its start instead.
  """
  def rename_caret_left(%State{} = state) when is_rename_selection(state),
    do: %{state | rename_caret: rename_selection_start(state), rename_anchor: nil}

  def rename_caret_left(%State{rename_caret: caret} = state),
    do: %{state | rename_caret: max(caret - 1, 0), rename_anchor: nil}

  @doc """
  Move the caret one grapheme right, stopping at the end of the name.
  With a selection, the caret goes to its end instead.
  """
  def rename_caret_right(%State{} = state) when is_rename_selection(state),
    do: %{state | rename_caret: rename_selection_end(state), rename_anchor: nil}

  def rename_caret_right(%State{rename_value: value, rename_caret: caret} = state),
    do: %{state | rename_caret: min(caret + 1, String.length(value)), rename_anchor: nil}

  @doc "Move the caret to the start of the name."
  def rename_caret_home(%State{} = state), do: %{state | rename_caret: 0, rename_anchor: nil}

  @doc "Move the caret to the end of the name."
  def rename_caret_end(%State{rename_value: value} = state),
    do: %{state | rename_caret: String.length(value), rename_anchor: nil}

  @doc """
  Move the caret by `motion` (`:left`, `:right`, `:home`, `:end`, `:word_left`,
  `:word_right`, or `{:at, index}` for a click), dropping any selection. A word
  move steps from the caret.
  """
  def rename_move(%State{} = state, :left), do: rename_caret_left(state)
  def rename_move(%State{} = state, :right), do: rename_caret_right(state)
  def rename_move(%State{} = state, :home), do: rename_caret_home(state)
  def rename_move(%State{} = state, :end), do: rename_caret_end(state)

  def rename_move(%State{} = state, {:at, index}),
    do: %{state | rename_caret: index, rename_anchor: nil}

  def rename_move(%State{} = state, motion) when motion in [:word_left, :word_right],
    do: %{state | rename_caret: rename_target(state, motion), rename_anchor: nil}

  @doc """
  Move the caret by `motion` and select what it passed over (Shift held).
  The selection keeps the end it started from; with none, it starts at the
  caret. Moving back onto the anchor leaves nothing selected.
  """
  def rename_select_to(%State{rename_caret: caret} = state, motion) do
    anchor = if is_rename_selection(state), do: state.rename_anchor, else: caret
    target = rename_target(state, motion)

    # An anchor left on the caret would come back as a selection as soon as
    # Backspace moved the caret off it.
    %{state | rename_anchor: if(target == anchor, do: nil, else: anchor), rename_caret: target}
  end

  @doc "The selected grapheme range `{start, end}`, or nil when nothing is selected."
  def rename_selection(%State{} = state) when is_rename_selection(state),
    do: {rename_selection_start(state), rename_selection_end(state)}

  def rename_selection(%State{}), do: nil

  @doc "The selected part of the name, or nil when nothing is selected."
  def rename_selected_text(%State{rename_value: value} = state) when is_rename_selection(state) do
    from = rename_selection_start(state)
    String.slice(value, from, rename_selection_end(state) - from)
  end

  def rename_selected_text(%State{}), do: nil

  defp rename_target(%State{rename_caret: caret}, :left), do: max(caret - 1, 0)

  defp rename_target(%State{rename_value: value, rename_caret: caret}, :right),
    do: min(caret + 1, String.length(value))

  defp rename_target(%State{}, {:at, index}), do: index
  defp rename_target(%State{}, :home), do: 0
  defp rename_target(%State{rename_value: value}, :end), do: String.length(value)

  # Words are the one-line TextField's (find, replace, Save As): skip a run of
  # spaces, then a run of anything else, so every one-line field steps alike.
  defp rename_target(%State{rename_value: value, rename_caret: caret}, :word_left) do
    graphemes = String.graphemes(value)

    caret
    |> rename_skip_left(graphemes, &(&1 == " "))
    |> rename_skip_left(graphemes, &(&1 != " "))
  end

  defp rename_target(%State{rename_value: value, rename_caret: caret}, :word_right) do
    graphemes = String.graphemes(value)

    caret
    |> rename_skip_right(graphemes, &(&1 != " "))
    |> rename_skip_right(graphemes, &(&1 == " "))
  end

  defp rename_skip_left(caret, graphemes, condition) do
    if caret > 0 and condition.(Enum.at(graphemes, caret - 1)),
      do: rename_skip_left(caret - 1, graphemes, condition),
      else: caret
  end

  defp rename_skip_right(caret, graphemes, condition) do
    if caret < length(graphemes) and condition.(Enum.at(graphemes, caret)),
      do: rename_skip_right(caret + 1, graphemes, condition),
      else: caret
  end

  defp split_rename(value, caret) do
    {String.slice(value, 0, caret), String.slice(value, caret..-1//1)}
  end

  defp rename_selection_start(%State{rename_anchor: anchor, rename_caret: caret}),
    do: min(anchor, caret)

  defp rename_selection_end(%State{rename_anchor: anchor, rename_caret: caret}),
    do: max(anchor, caret)

  defp delete_rename_selection(%State{rename_value: value} = state)
       when is_rename_selection(state) do
    from = rename_selection_start(state)
    to = rename_selection_end(state)

    %{
      state
      | rename_value: String.slice(value, 0, from) <> String.slice(value, to..-1//1),
        rename_caret: from,
        rename_anchor: nil
    }
  end

  defp delete_rename_selection(%State{} = state), do: %{state | rename_anchor: nil}

  # Private helpers

  defp auto_scroll_to_item(%State{} = state, item_id) do
    case Map.get(state.item_bounds, item_id) do
      nil ->
        state

      bounds ->
        # Use scroll_to_show to make item visible with small margin. Only the
        # row's height matters: its bounds are wider than a narrow pane, so
        # showing the whole row pushed the tree sideways on every Down. The
        # horizontal scrollbar is drawn over the view's bottom: clear it too.
        rect = {bounds.x, bounds.y, bounds.width, bounds.height + State.bottom_clearance(state)}
        new_scroll = scroll_to_show(state.scroll, rect, 4)
        %{state | scroll: %{new_scroll | offset_x: state.scroll.offset_x}}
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
