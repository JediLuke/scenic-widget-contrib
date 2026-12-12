defmodule ScenicWidgets.SideNav.Api do
  @moduledoc """
  Public API for the SideNav component.
  Provides functions to control the sidebar programmatically.

  ## Usage

      # Set active item (auto-expands ancestors)
      SideNav.Api.set_active(state, "my_item_id")

      # Toggle expansion
      SideNav.Api.toggle_expand(state, "parent_id")

      # Update tree data
      SideNav.Api.update_tree(state, new_tree)

      # Filter/search
      SideNav.Api.set_filter(state, "search term")
  """

  use Widgex.Scrollable, direction: :vertical

  alias ScenicWidgets.SideNav.{State, Item}
  alias Widgex.Scroll.ScrollState

  @doc """
  A host re-rendered with new props (`handle_update/3`); `old` are the props
  it gave last. When only `pointer?` changed (a modal dialog opened or closed
  over the nav), only the pointer is taken: the tree, the frame and the active
  row are the ones the nav already holds, so a row the user just clicked
  keeps its selection. Any other change is `take_update/2`.
  """
  def take_props(%State{} = state, old, new) do
    if Map.delete(old, :pointer?) == Map.delete(new, :pointer?) do
      State.take_pointer(state, Map.get(new, :pointer?, true))
    else
      take_update(state, new)
    end
  end

  @doc """
  Fold a host's new props into a running navigator, as `handle_update/3`
  does when the host re-renders: the frame, the theme, the tree and the
  active item, and whether the pointer reaches the nav (`pointer?`), are
  the host's; the scroll offset (clamped to a new frame),
  the expanded folders and the selection stay the user's.

  The frame and theme go in first, so the tree's bounds and content size
  are measured against them.
  """
  def take_update(%State{} = state, %{frame: frame, tree: tree} = data) do
    state
    |> resize(frame)
    |> Map.put(:theme, Map.merge(state.theme, Map.get(data, :theme, %{})))
    |> update_tree(tree)
    |> take_active(Map.get(data, :active_id))
    |> State.take_pointer(Map.get(data, :pointer?, true))
  end

  # The host's props name the active row on every re-render, often a row the
  # user did not act on (the host's own current item after the user opened
  # something else). A one-row selection follows it, but the keyboard focus
  # stays where the user left it, so Down/Enter carry on from that row.
  defp take_active(%State{active_id: item_id} = state, item_id) do
    State.set_active(state, item_id)
  end

  defp take_active(%State{} = state, item_id) do
    state
    |> State.set_active(item_id)
    |> State.selection_follows_active(false)
  end

  @doc """
  Give the navigator a new frame, keeping its scroll offset where the new
  viewport still allows it (a shorter frame clamps it).
  """
  def resize(%State{frame: frame} = state, frame), do: state

  def resize(%State{} = state, frame) do
    resized_scroll = ScrollState.update_viewport_size(state.scroll, frame)

    new_scroll =
      %{
        resized_scroll
        | offset_x: min(resized_scroll.offset_x, ScrollState.max_offset_x(resized_scroll)),
          offset_y: min(resized_scroll.offset_y, ScrollState.max_offset_y(resized_scroll))
      }
      |> State.sync_scrollbar_visibility()

    %{state | frame: frame, scroll: new_scroll}
  end

  @doc """
  Set the active (selected) item.
  Automatically expands ancestors to make it visible. When the active row
  moves, a one-row selection moves with it, and the keyboard focus too when
  it was on that row (`State.selection_follows_active/2`): this is the host
  saying "this row is current now" (a `{:set_active, id}` put), as a click on
  it would.
  """
  def set_active(%State{active_id: item_id} = state, item_id) do
    State.set_active(state, item_id)
  end

  def set_active(%State{} = state, item_id) do
    state
    |> State.set_active(item_id)
    |> State.selection_follows_active(true)
  end

  @doc """
  Make a row current and scroll it into view: the host saying "show the user
  this row" (a `{:reveal, id}` put), e.g. after a gesture elsewhere on the
  screen named it (Merlinex M-463: a card's "in: List" chip). As
  `set_active/2`, plus the scroll a keyboard move to the row makes: vertical
  only, so a narrow frame is not scrolled sideways by the row's fixed width.
  """
  def reveal(%State{} = state, item_id) do
    state
    |> set_active(item_id)
    |> scroll_row_into_view(item_id)
  end

  @doc """
  Scroll the row the focus ring is on (the keyboard's row, else the current
  one) into view, vertically only, and change nothing else: no row is made
  current or selected. A host that hands the SideNav the keyboard by a key
  (`:focus_and_reveal`; Merlinex M-716, Ctrl+B) shows the user where the
  keys went, as the first arrow press would.
  """
  def reveal_focus(%State{} = state) do
    case state.focused_id || state.active_id do
      nil -> state
      item_id -> scroll_row_into_view(state, item_id)
    end
  end

  # A row the host names before its refreshed tree holds it (a List created
  # a moment ago) has no bounds yet, as in `set_active/2`: it is made current
  # and its row shows lit when the tree arrives, unscrolled.
  defp scroll_row_into_view(%State{} = state, item_id) do
    case Map.get(state.item_bounds, item_id) do
      nil ->
        state

      %{x: x, y: y, height: height} ->
        %{state | scroll: scroll_to_show(state.scroll, {x, y, 1, height}, 4)}
    end
  end

  @doc """
  Take rows out of the selection: the host saying "these rows no longer
  stand for anything current" (a `{:deselect, ids}` put), e.g. a document
  row whose document was closed. Ids not selected are ignored; the active
  row, the keyboard focus and the expansion stay as they are.
  """
  def deselect(%State{} = state, item_ids) when is_list(item_ids) do
    %{state | selected_ids: MapSet.difference(state.selected_ids, MapSet.new(item_ids))}
  end

  @doc """
  Toggle expansion state of a node.
  """
  def toggle_expand(%State{} = state, item_id) do
    State.toggle_expanded(state, item_id)
  end

  @doc """
  Expand a node (if not already expanded).
  """
  def expand(%State{} = state, item_id) do
    State.expand(state, item_id)
  end

  @doc """
  Collapse a node (if expanded).
  """
  def collapse(%State{} = state, item_id) do
    State.collapse(state, item_id)
  end

  @doc """
  Expand all nodes in the tree.
  """
  def expand_all(%State{} = state) do
    all_ids =
      Item.flatten(state.tree)
      |> Enum.filter(&Item.has_children?/1)
      |> Enum.map(&Item.get_id/1)

    new_expanded = MapSet.new(all_ids)
    new_bounds = State.calculate_item_bounds(state.tree, state.theme, new_expanded)

    %{state | expanded: new_expanded, item_bounds: new_bounds}
  end

  @doc """
  Collapse all nodes in the tree.
  """
  def collapse_all(%State{} = state) do
    new_bounds = State.calculate_item_bounds(state.tree, state.theme, MapSet.new())
    %{state | expanded: MapSet.new(), item_bounds: new_bounds}
  end

  @doc """
  Update the tree structure.
  Preserves expansion state for items that still exist.
  """
  def update_tree(%State{} = state, new_tree) do
    # Get IDs from new tree
    new_ids =
      Item.flatten(new_tree)
      |> Enum.map(&Item.get_id/1)
      |> MapSet.new()

    # Keep only expanded IDs that still exist. Items the caller did not have
    # before arrive with their own `expanded:` preference (a search-results
    # tree wants each file open); items the user already collapsed stay so.
    remap = fn id -> remap_path(id, state.pending_path_moves) end
    remapped_expanded = MapSet.new(state.expanded, remap)
    old_ids = state.tree |> Item.flatten() |> Enum.map(&Item.get_id/1) |> MapSet.new()

    newly_expanded =
      new_tree
      |> Item.flatten()
      |> Enum.filter(&(Item.is_expanded?(&1) and not MapSet.member?(old_ids, Item.get_id(&1))))
      |> Enum.map(&Item.get_id/1)
      |> MapSet.new()

    new_expanded =
      remapped_expanded
      |> MapSet.intersection(new_ids)
      |> MapSet.union(newly_expanded)

    # Recalculate bounds
    new_bounds = State.calculate_item_bounds(new_tree, state.theme, new_expanded)

    content_width =
      new_tree
      |> State.calculate_content_width(state.theme, new_expanded)
      |> State.scroll_content_width(new_bounds, state.frame, state.overflow_x)

    content_height = State.scroll_content_height(new_bounds, content_width, state.frame)

    new_scroll =
      state.scroll
      |> update_content_size(content_width, content_height)
      |> State.sync_scrollbar_visibility()

    active_id = remap.(state.active_id)
    active_id = if MapSet.member?(new_ids, active_id), do: active_id
    focused_id = remap.(state.focused_id)
    focused_id = if MapSet.member?(new_ids, focused_id), do: focused_id
    selected_ids = state.selected_ids |> MapSet.new(remap) |> MapSet.intersection(new_ids)

    selection_anchor =
      anchor = remap.(state.selection_anchor)

    if MapSet.member?(new_ids, anchor), do: anchor

    %{
      state
      | tree: new_tree,
        expanded: new_expanded,
        item_bounds: new_bounds,
        scroll: new_scroll,
        active_id: active_id,
        focused_id: focused_id,
        selected_ids: selected_ids,
        selection_anchor: selection_anchor,
        pending_path_moves: []
    }
  end

  defp remap_path(nil, _moves), do: nil

  defp remap_path(path, moves) when is_binary(path) do
    Enum.find_value(moves, path, fn {source, destination} ->
      cond do
        path == source ->
          destination

        descendant_path?(path, source) ->
          Path.join(destination, Path.relative_to(path, source))

        true ->
          nil
      end
    end)
  end

  defp descendant_path?(candidate, directory) do
    relative = Path.relative_to(candidate, directory)
    relative != candidate and relative != "." and not String.starts_with?(relative, "..")
  end

  @doc """
  Set a filter/search term.
  Returns updated state with filtered tree.

  Only items matching the filter (or their ancestors/descendants) are visible.
  """
  def set_filter(%State{} = state, filter_term) when is_binary(filter_term) do
    if String.trim(filter_term) == "" do
      # Empty filter - show original tree
      %{state | tree: state.tree}
    else
      # Filter tree and auto-expand matches
      filtered_tree = filter_tree(state.tree, filter_term)

      # Auto-expand all items in filtered view
      all_ids =
        Item.flatten(filtered_tree)
        |> Enum.filter(&Item.has_children?/1)
        |> Enum.map(&Item.get_id/1)

      new_expanded = MapSet.new(all_ids)
      new_bounds = State.calculate_item_bounds(filtered_tree, state.theme, new_expanded)

      %{state | tree: filtered_tree, expanded: new_expanded, item_bounds: new_bounds}
    end
  end

  @doc """
  Clear any active filter.
  """
  def clear_filter(%State{} = state) do
    set_filter(state, "")
  end

  @doc """
  Update the theme.
  Recalculates bounds if dimensions changed.
  """
  def update_theme(%State{} = state, theme_updates) do
    new_theme = Map.merge(state.theme, theme_updates)

    # Check if dimension-related properties changed. The font size is one:
    # wider text is wider content, and a title that fit at 13pt scrolls at 26.
    dimension_keys = [:item_height, :indent, :font_size, :chevron_margin]
    dimensions_changed? = Enum.any?(dimension_keys, &Map.has_key?(theme_updates, &1))

    if dimensions_changed? do
      # Recalculate bounds with new dimensions, and tell the scroll state the
      # content is a different size now. Bounds alone used to be recomputed
      # here, so a zoom that made the tree taller than its frame drew every
      # row at the new height and no scrollbar: the scroll state still
      # believed the content fit.
      new_bounds = State.calculate_item_bounds(state.tree, new_theme, state.expanded)

      content_width =
        state.tree
        |> State.calculate_content_width(new_theme, state.expanded)
        |> State.scroll_content_width(new_bounds, state.frame)

      content_height = State.scroll_content_height(new_bounds, content_width, state.frame)

      new_scroll =
        state.scroll
        |> State.update_content_size(content_width, content_height)
        |> State.sync_scrollbar_visibility()

      %{state | theme: new_theme, item_bounds: new_bounds, scroll: new_scroll}
    else
      # Just update colors, no need to recalculate bounds
      %{state | theme: new_theme}
    end
  end

  @doc """
  Scroll to make a specific item visible.
  """
  def scroll_to_item(%State{} = state, item_id) do
    case Map.get(state.item_bounds, item_id) do
      nil ->
        state

      bounds ->
        # Use scroll_to_show to make item visible with small margin
        rect = {bounds.x, bounds.y, bounds.width, bounds.height}
        new_scroll = scroll_to_show(state.scroll, rect, 4)
        %{state | scroll: new_scroll}
    end
  end

  @doc """
  Get list of all item IDs in the tree (flat list).
  """
  def all_item_ids(%State{} = state) do
    Item.flatten(state.tree)
    |> Enum.map(&Item.get_id/1)
  end

  @doc """
  Get list of visible item IDs (respecting collapsed parents).
  """
  def visible_item_ids(%State{} = state) do
    State.visible_items(state)
  end

  @doc """
  Find an item by ID.
  """
  def find_item(%State{} = state, item_id) do
    Item.find_by_id(state.tree, item_id)
  end

  @doc """
  Check if an item is expanded.
  """
  def expanded?(%State{} = state, item_id) do
    MapSet.member?(state.expanded, item_id)
  end

  @doc """
  Check if an item is the active item.
  """
  def active?(%State{} = state, item_id) do
    state.active_id == item_id
  end

  @doc """
  Check if an item is focused (keyboard navigation).
  """
  def focused?(%State{} = state, item_id) do
    state.focused_id == item_id
  end

  # Private helpers

  defp filter_tree(tree, filter_term) when is_list(tree) do
    normalized_filter = String.downcase(filter_term)

    tree
    |> Enum.map(fn item ->
      filter_item(item, normalized_filter)
    end)
    |> Enum.filter(&(&1 != nil))
  end

  defp filter_item(item, filter_term) do
    title_matches =
      String.downcase(Item.get_title(item))
      |> String.contains?(filter_term)

    has_children = Item.has_children?(item)

    cond do
      # Title matches - include item and all children
      title_matches ->
        item

      # Has children - check if any children match
      has_children ->
        filtered_children = filter_tree(Item.get_children(item), filter_term)

        if length(filtered_children) > 0 do
          # Include this item with filtered children
          %{item | children: filtered_children}
        else
          nil
        end

      # Leaf item that doesn't match
      true ->
        nil
    end
  end
end
