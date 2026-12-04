defmodule ScenicWidgets.MenuBar.Reducer do
  @moduledoc """
  State reduction logic for the MenuBar component.
  Handles user input and state transitions.
  """
  
  alias ScenicWidgets.MenuBar.State
  
  @doc """
  Handle cursor position updates.
  """
  def handle_cursor_pos(%State{} = state, coords) do
    require Logger
    # Logger.debug("Reducer.handle_cursor_pos: coords=#{inspect(coords)}, active_menu=#{inspect(state.active_menu)}, active_sub_menus=#{inspect(state.active_sub_menus)}")

    cond do
      # Check if cursor is in menu bar
      State.point_in_menu_bar?(state, coords) ->
        case State.find_hovered_menu(state, coords) do
          nil -> 
            # Logger.debug("No menu hovered")
            %{state | hovered_item: nil}
          menu_id ->
            # Logger.debug("Hovered menu: #{inspect(menu_id)}, current active: #{inspect(state.active_menu)}")
            new_state = %{state | hovered_item: menu_id}
            
            cond do
              # In hover_activate mode, open menu on hover
              state.hover_activate && state.active_menu == nil ->
                # Logger.debug("Hover activate: opening menu #{inspect(menu_id)}")
                %{new_state | active_menu: menu_id, hovered_dropdown: nil, active_sub_menus: %{}}
              
              # If a dropdown is open and we hover a different menu, switch to it
              state.active_menu != nil && state.active_menu != menu_id ->
                # Logger.debug("Switching active menu from #{inspect(state.active_menu)} to #{inspect(menu_id)}")
                %{new_state | active_menu: menu_id, hovered_dropdown: nil, active_sub_menus: %{}}
              
              true ->
                new_state
            end
        end
      
      # Check if cursor is in active dropdown
      state.active_menu != nil ->
        # First check if we're in a sub-menu
        case State.point_in_sub_menu?(state, coords) do
          {:ok, {parent_menu, sub_menu_id, hovered_item}} ->
            # Mouse is in an active sub-menu!
            # Logger.debug("In sub-menu #{inspect(sub_menu_id)}, hovering item: #{inspect(hovered_item)}")

            # Get the currently active child of this sub-menu (if any)
            old_child = Map.get(state.active_sub_menus, sub_menu_id)

            # If the hovered item is itself a sub-menu, open it
            new_sub_menus = if is_sub_menu_item?(state, sub_menu_id, hovered_item) do
              # Check if we're switching to a different sub-sub-menu
              base_menus = if old_child && old_child != hovered_item do
                # Different sub-sub-menu - close the old one and its children
                close_sub_menu_and_children(state.active_sub_menus, old_child)
              else
                state.active_sub_menus
              end

              # Add both the current sub-menu AND the nested one
              base_menus
              |> Map.put(parent_menu, sub_menu_id)
              |> Map.put(sub_menu_id, hovered_item)
            else
              # Just keep the current sub-menu open, close any nested ones
              base_menus = if old_child do
                close_sub_menu_and_children(state.active_sub_menus, old_child)
              else
                state.active_sub_menus
              end

              base_menus
              |> Map.put(parent_menu, sub_menu_id)
            end

            %{state |
              hovered_dropdown: if(hovered_item, do: {sub_menu_id, hovered_item}, else: nil),
              hovered_item: state.active_menu,
              active_sub_menus: new_sub_menus
            }

          :not_in_sub_menu ->
            # Not in sub-menu, check main dropdown
            # A disabled item is hovered as the dropdown's padding is: no light.
            case state |> State.point_in_dropdown?(coords) |> pass_disabled() do
              {true, {item_id, :sub_menu}} ->
                # Hovering over a sub-menu item in main dropdown
                # Logger.debug("Hovering over sub-menu trigger: #{inspect(item_id)}")

                # Get the currently active sub-menu for this dropdown (if any)
                old_sub_menu = Map.get(state.active_sub_menus, state.active_menu)

                # Close any nested sub-menus from the old sub-menu, but keep the new one
                new_sub_menus = if old_sub_menu && old_sub_menu != item_id do
                  # Different sub-menu - close the old one and its children
                  close_sub_menu_and_children(state.active_sub_menus, old_sub_menu)
                  |> Map.put(state.active_menu, item_id)
                else
                  # Same sub-menu or no previous sub-menu - just update
                  Map.put(state.active_sub_menus, state.active_menu, item_id)
                end

                %{state |
                  hovered_dropdown: {state.active_menu, item_id},
                  hovered_item: state.active_menu,
                  active_sub_menus: new_sub_menus
                }
              {true, {item_id, :item}} ->
                # Regular menu item (not a sub-menu)
                # Close any sub-menus for the current active menu AND their children
                # Logger.debug("Hovering over regular item: #{inspect(item_id)}, clearing sub-menus for #{inspect(state.active_menu)}")

                # Get the child sub-menu of the active menu (if any) and close it recursively
                new_sub_menus = case Map.get(state.active_sub_menus, state.active_menu) do
                  nil -> state.active_sub_menus
                  child_sub_menu_id ->
                    # Close this child and all its descendants
                    close_sub_menu_and_children(state.active_sub_menus, child_sub_menu_id)
                    |> Map.delete(state.active_menu)
                end

                %{state |
                  hovered_dropdown: {state.active_menu, item_id},
                  hovered_item: state.active_menu,
                  active_sub_menus: new_sub_menus
                }
              {true, nil} ->
                # In dropdown area but not over a specific item
                # Clear sub-menus for this dropdown AND their children
                new_sub_menus = case Map.get(state.active_sub_menus, state.active_menu) do
                  nil -> state.active_sub_menus
                  child_sub_menu_id ->
                    close_sub_menu_and_children(state.active_sub_menus, child_sub_menu_id)
                    |> Map.delete(state.active_menu)
                end

                %{state |
                  hovered_dropdown: nil,
                  active_sub_menus: new_sub_menus
                }
              {false, _} ->
                # Mouse left dropdown area - check if we should close it
                # IMPORTANT: Don't close if we have active sub-menus (user might be moving to them)
                if outside_menu_area?(state, coords) do
                  # Logger.debug("Outside menu area, active_sub_menus: #{inspect(state.active_sub_menus)}")
                  if map_size(state.active_sub_menus) > 0 do
                    # Keep menus open if sub-menus are active
                    # Logger.debug("Keeping menus open due to active sub-menus")
                    %{state | hovered_dropdown: nil}
                  else
                    # Logger.debug("Closing all menus")
                    %{state | active_menu: nil, hovered_item: nil, hovered_dropdown: nil, active_sub_menus: %{}}
                  end
                else
                  # Mouse might be in grace area between dropdown and sub-menu
                  %{state | hovered_dropdown: nil}
                end
            end
        end
      
      # Cursor is outside menu area
      true ->
        %{state | hovered_item: nil, hovered_dropdown: nil}
    end
  end
  
  @doc """
  The pointer left a menu header (Scenic's `:cursor_leave` from its hit area).
  With no menu open the bar hears no cursor move once the pointer is off it,
  so this is the one way the header learns to stop being lit. A leave from a
  header that no longer holds the hover (the pointer went straight to the next
  header, whose `:cursor_pos` came first) changes nothing, and while a menu is
  open the bar captures the pointer and `handle_cursor_pos/2` decides.
  """
  def handle_cursor_leave(%State{active_menu: nil, hovered_item: menu_id} = state, menu_id),
    do: %{state | hovered_item: nil}

  def handle_cursor_leave(%State{} = state, _menu_id), do: state

  @doc """
  Handle click events.
  """
  def handle_click(%State{} = state, coords) do
    require Logger
    # Logger.debug("Reducer.handle_click: coords=#{inspect(coords)}, frame=#{inspect(state.frame)}")
    
    cond do
      # Click on menu header
      State.point_in_menu_bar?(state, coords) ->
        # Logger.debug("Click is in menu bar")
        case State.find_hovered_menu(state, coords) do
          nil -> 
            # Logger.debug("No menu found at click position")
            {:noop, state}
          menu_id ->
            # Logger.debug("Clicked on menu: #{inspect(menu_id)}")
            if state.active_menu == menu_id do
              # Clicking active menu closes it, and its header is drawn as
              # closed: with no menu open no cursor move reaches the bar
              # once the pointer leaves, so a hover left here stays (F-110).
              # Its sub-menus close with it: kept, one stayed drawn without
              # its parent, its rows dead (Merlinex M-628, F-523).
              # Logger.debug("Closing active menu: #{inspect(menu_id)}")
              new_state = %{state | active_menu: nil, hovered_item: nil, hovered_dropdown: nil, active_sub_menus: %{}}
              {:noop, new_state}
            else
              # Open this menu
              # Logger.debug("Opening menu: #{inspect(menu_id)}")
              # Another menu's open sub-menus close, as on a hover onto this
              # header (M-628).
              new_state = %{state | active_menu: menu_id, hovered_dropdown: nil, active_sub_menus: %{}}
              {:noop, new_state}
            end
        end
      
      # Click in dropdown or sub-menu
      state.active_menu != nil ->
        # First check if click is in a sub-menu
        case State.point_in_sub_menu?(state, coords) do
          {:ok, {_parent_id, _sub_menu_id, item_id}} when not is_nil(item_id) ->
            # Clicked on an item inside a sub-menu
            # Logger.debug("Clicked on sub-menu item: #{inspect(item_id)}")

            # Close menu and notify parent
            new_state = %{state | active_menu: nil, hovered_item: nil, hovered_dropdown: nil, active_sub_menus: %{}}
            {:menu_item_clicked, item_id, new_state}

          {:ok, {_parent_id, _sub_menu_id, nil}} ->
            # Inside an open sub-menu but on no item that chooses (a
            # disabled row, a separator, its padding): the menu stays open,
            # as it does for those in the dropdown.
            {:noop, state}

          _ ->
            # Not in sub-menu, check main dropdown
            case State.point_in_dropdown?(state, coords) do
              {true, {item_id, :sub_menu}} ->
                # Clicked on sub-menu trigger - don't close, just activate it
                # Logger.debug("Clicked on sub-menu: #{inspect(item_id)}")
                new_state = %{state | active_sub_menus: Map.put(state.active_sub_menus, state.active_menu, item_id)}
                {:noop, new_state}
              {true, {_item_id, :disabled}} ->
                # A disabled item chooses nothing and the menu stays open.
                {:noop, state}
              {true, {item_id, :item}} ->
                # Regular menu item clicked
                # Logger.debug("Clicked on menu item: #{inspect(item_id)}")

                # Check if this item has an action callback
                action = get_item_action(state, item_id)

                # Execute the action if it exists
                if is_function(action, 0) do
                  # Logger.debug("Executing action callback for #{inspect(item_id)}")
                  action.()
                end

                # Close menu and notify parent
                new_state = %{state | active_menu: nil, hovered_item: nil, hovered_dropdown: nil, active_sub_menus: %{}}
                {:menu_item_clicked, item_id, new_state}
              _ ->
                # Click outside - close menu
                new_state = %{state | active_menu: nil, hovered_item: nil, hovered_dropdown: nil, active_sub_menus: %{}}
                {:noop, new_state}
            end
        end
      
      # Click outside menu entirely
      true ->
        {:noop, state}
    end
  end
  
  @doc """
  A press of a button other than the left one (`:btn_right`, `:btn_middle`),
  or a left press with a modifier held, while a menu is open (Merlinex
  M-552, F-455; M-556): outside the bar, the
  dropdown and every open sub-menu it closes the menu, as a left press there
  does and as GTK, Windows and macOS menus do; on the bar or in the menu it
  changes nothing (it chooses no item and opens no header). With no menu
  open, nothing changes.
  """
  def handle_other_press(%State{active_menu: nil} = state, _coords), do: state

  def handle_other_press(%State{} = state, coords) do
    inside? =
      State.point_in_menu_bar?(state, coords) or
        State.point_in_sub_menu?(state, coords) != :not_in_sub_menu or
        elem(State.point_in_dropdown?(state, coords), 0)

    if inside?,
      do: state,
      else: %{state | active_menu: nil, hovered_item: nil, hovered_dropdown: nil, active_sub_menus: %{}}
  end

  defp outside_menu_area?(%State{frame: frame, dropdown_bounds: bounds, active_menu: menu_id, active_sub_menus: sub_menus} = state, {x, y}) do
    dropdown = Map.get(bounds, menu_id)

    # Check if outside menu bar (relative to component origin)
    outside_menu_bar = y < 0 || y > 40 ||
                      x < 0 || x > frame.size.width

    # Check if outside dropdown (if one is open)
    outside_dropdown = if dropdown do
      # Base dropdown bounds
      in_dropdown = x >= dropdown.x && x <= dropdown.x + dropdown.width &&
                   y >= dropdown.y && y <= dropdown.y + dropdown.height

      # Check if we're in any active sub-menu area
      # When a sub-menu is active, expand the valid area SIGNIFICANTLY to include nested menus
      in_submenu_area = if map_size(sub_menus) > 0 do
        # Calculate grace area based on nesting depth
        # Each level adds 150px (width of a menu), plus extra room for mouse movement
        nesting_depth = map_size(sub_menus)
        grace_width = nesting_depth * 150 + 200  # Extra padding for safety

        # Expand the valid area to the right to accommodate nested menus
        x >= dropdown.x && x <= dropdown.x + dropdown.width + grace_width &&
        y >= dropdown.y - 50 && y <= dropdown.y + dropdown.height + 50  # Vertical grace too
      else
        false
      end

      not (in_dropdown or in_submenu_area)
    else
      true
    end

    outside_menu_bar && outside_dropdown
  end
  
  @doc """
  Escape closes the innermost open level (Merlinex M-540, F-443), as GTK,
  Windows and macOS menus do: the deepest open sub-menu first, lighting its
  header in the level it was opened from (as Left does), and the menu itself
  only when no sub-menu is open. With no menu open, nothing changes.
  """
  def handle_escape(%State{active_menu: nil} = state), do: state

  def handle_escape(%State{active_sub_menus: sub_menus} = state) when map_size(sub_menus) == 0 do
    %{state | active_menu: nil, hovered_item: nil, hovered_dropdown: nil, active_sub_menus: %{}}
  end

  def handle_escape(%State{active_sub_menus: sub_menus} = state) do
    # The open sub-menus are a chain, each keyed by the level it was opened
    # from: the deepest is the one that opened nothing itself.
    deepest = sub_menus |> Map.values() |> Enum.find(&(not Map.has_key?(sub_menus, &1)))
    parent = parent_level(state, deepest)
    %{state | hovered_dropdown: {parent, deepest}, active_sub_menus: Map.delete(sub_menus, parent)}
  end

  @doc """
  A key pressed while a menu is open (Merlinex M-461, F-368).

  The keys act on the *level* of the lit row: the open dropdown, or a
  sub-menu opened from it (with nothing lit, the dropdown).

  - Down / Up light the next / previous row of that level that a press would
    act on (an item or a sub-menu's header), wrapping round and passing
    separators and disabled rows by. With nothing lit, Down lights the
    first and Up the last. Lighting a row closes the sub-menus opened from
    its level, as the pointer moving onto an item does.
  - Right on a sub-menu's header opens it and lights its first row; Left in
    a sub-menu closes it and lights its header again. Anywhere else Right /
    Left open the next / previous menu of the bar, wrapping, nothing lit.
  - Enter chooses the lit row as a press on it does: an item closes the menu
    (`{:menu_item_clicked, id, state}`; an item of the dropdown runs its
    action first), a sub-menu's header opens it as Right does. With nothing
    lit it does nothing.

  Returns `{:noop, state}` or `{:menu_item_clicked, item_id, state}`. With
  no menu open every key is `{:noop, state}`, unchanged.
  """
  def handle_key(%State{active_menu: nil} = state, _key), do: {:noop, state}

  def handle_key(%State{} = state, key) when key in [:key_down, :key_up] do
    {level, lit} = lit_row(state)
    rows = level |> level_rows(state) |> Enum.map(&elem(&1, 0))

    case rows do
      [] ->
        {:noop, state}

      _ ->
        next =
          case {Enum.find_index(rows, &(&1 == lit)), key} do
            {nil, :key_down} -> List.first(rows)
            {nil, :key_up} -> List.last(rows)
            {i, :key_down} -> Enum.at(rows, rem(i + 1, length(rows)))
            {i, :key_up} -> Enum.at(rows, rem(i - 1 + length(rows), length(rows)))
          end

        {:noop, light_row(state, level, next)}
    end
  end

  def handle_key(%State{} = state, :key_right) do
    case lit_row(state) do
      {level, lit} when is_binary(lit) ->
        if row_type(state, level, lit) == :sub_menu,
          do: {:noop, enter_sub_menu(state, level, lit)},
          else: {:noop, step_menu(state, 1)}

      _ ->
        {:noop, step_menu(state, 1)}
    end
  end

  def handle_key(%State{active_menu: menu_id} = state, :key_left) do
    case lit_row(state) do
      {^menu_id, _lit} ->
        {:noop, step_menu(state, -1)}

      {sub_menu_id, _lit} ->
        parent = parent_level(state, sub_menu_id)
        sub_menus = close_sub_menu_and_children(state.active_sub_menus, sub_menu_id)
        {:noop, %{state | hovered_dropdown: {parent, sub_menu_id}, active_sub_menus: sub_menus}}
    end
  end

  def handle_key(%State{} = state, :key_enter) do
    case lit_row(state) do
      {_level, nil} ->
        {:noop, state}

      {level, item_id} ->
        case row_type(state, level, item_id) do
          :sub_menu -> {:noop, enter_sub_menu(state, level, item_id)}
          :item -> choose_row(state, level, item_id)
        end
    end
  end

  def handle_key(%State{} = state, _key), do: {:noop, state}

  defp choose_row(%State{active_menu: menu_id} = state, level, item_id) do
    # As a press does: only an item of the dropdown itself has its action run.
    if level == menu_id do
      action = get_item_action(state, item_id)
      if is_function(action, 0), do: action.()
    end

    {:menu_item_clicked, item_id,
     %{state | active_menu: nil, hovered_item: nil, hovered_dropdown: nil, active_sub_menus: %{}}}
  end

  defp step_menu(%State{} = state, step) do
    menus = Enum.map(state.menu_map, fn {menu_id, _} -> menu_id end)
    i = Enum.find_index(menus, &(&1 == state.active_menu))
    menu_id = Enum.at(menus, rem(i + step + length(menus), length(menus)))
    %{state | active_menu: menu_id, hovered_item: menu_id, hovered_dropdown: nil, active_sub_menus: %{}}
  end

  # Open the sub-menu `sub_menu_id` (a row of `level`) and light its first
  # row; one with nothing to choose is opened with its header still lit.
  defp enter_sub_menu(state, level, sub_menu_id) do
    state = %{state | active_sub_menus: Map.put(state.active_sub_menus, level, sub_menu_id)}

    case level_rows(sub_menu_id, state) do
      [] -> state
      [{first, _} | _] -> %{state | hovered_dropdown: {sub_menu_id, first}}
    end
  end

  # `{level, lit row}`: the level the keys act on and its lit row (nil when
  # nothing is lit there). A lit row of a level no longer open counts as
  # nothing lit in the dropdown.
  defp lit_row(%State{active_menu: menu_id, hovered_dropdown: {level, item_id}} = state) do
    if level == menu_id or level in Map.values(state.active_sub_menus),
      do: {level, item_id},
      else: {menu_id, nil}
  end

  defp lit_row(%State{active_menu: menu_id}), do: {menu_id, nil}

  # The level a sub-menu was opened from.
  defp parent_level(%State{active_sub_menus: sub_menus}, sub_menu_id) do
    {parent, ^sub_menu_id} = Enum.find(sub_menus, fn {_k, v} -> v == sub_menu_id end)
    parent
  end

  defp row_type(state, level, item_id) do
    {^item_id, type} = level |> level_rows(state) |> List.keyfind(item_id, 0)
    type
  end

  # The rows of a level (the dropdown `active_menu`, or a sub-menu by its id)
  # that a press acts on, in menu order: `{id, :item | :sub_menu}`.
  defp level_rows(level, %State{active_menu: menu_id, menu_map: menu_map} = state) do
    items =
      if level == menu_id do
        {_label, items} = Map.fetch!(menu_map, menu_id)
        items
      else
        find_sub_menu_items(state, level)
      end

    Enum.flat_map(items, fn
      :separator -> []
      {_id, _label, :disabled} -> []
      {:sub_menu, label, _items} -> [{"submenu_#{String.downcase(String.replace(label, " ", "_"))}", :sub_menu}]
      item when is_tuple(item) -> [{elem(item, 0), :item}]
    end)
  end

  # Light `item_id` in `level` and close the sub-menus opened from that
  # level, as the pointer moving onto an item does.
  defp light_row(%State{} = state, level, item_id) do
    sub_menus =
      case Map.get(state.active_sub_menus, level) do
        nil -> state.active_sub_menus
        child -> state.active_sub_menus |> close_sub_menu_and_children(child) |> Map.delete(level)
      end

    %{state | hovered_dropdown: {level, item_id}, hovered_item: state.active_menu, active_sub_menus: sub_menus}
  end

  @doc """
  Get the action callback for a menu item by traversing the dropdown bounds.
  Returns nil if no action is found.
  """
  defp get_item_action(%State{dropdown_bounds: bounds, active_menu: active_menu}, item_id) do
    case Map.get(bounds, active_menu) do
      nil -> nil
      dropdown ->
        case get_in(dropdown, [:items, item_id, :action]) do
          action when is_function(action, 0) -> action
          _ -> nil
        end
    end
  end

  @doc """
  Check if an item within a sub-menu is itself a sub-menu (for nesting).
  Returns true if the hovered_item is a sub-menu within the parent sub_menu.
  """
  defp is_sub_menu_item?(_state, _sub_menu_id, nil), do: false
  defp is_sub_menu_item?(state, sub_menu_id, hovered_item) do
    require Logger
    # Find the sub-menu's items in dropdown bounds
    case find_sub_menu_items(state, sub_menu_id) do
      nil ->
        # Logger.debug("is_sub_menu_item?: find_sub_menu_items returned nil for sub_menu_id=#{inspect(sub_menu_id)}")
        false
      items ->
        # Check if this item has type :sub_menu or starts with "submenu_"
        result = String.starts_with?(to_string(hovered_item), "submenu_")
        # Logger.debug("is_sub_menu_item?: sub_menu_id=#{inspect(sub_menu_id)}, hovered_item=#{inspect(hovered_item)}, result=#{result}")
        result
    end
  end

  defp find_sub_menu_items(%State{menu_map: menu_map, active_menu: active_menu}, sub_menu_id) do
    require Logger
    # Search recursively through the menu structure starting from active menu
    case Map.get(menu_map, active_menu) do
      nil ->
        # Logger.debug("find_sub_menu_items: active_menu #{inspect(active_menu)} not found in menu_map")
        nil
      {_label, items} ->
        result = search_items_for_sub_menu(items, sub_menu_id)
        # Logger.debug("find_sub_menu_items: searching for #{inspect(sub_menu_id)} in active_menu #{inspect(active_menu)}, result=#{inspect(result != nil)}")
        result
    end
  end

  defp search_items_for_sub_menu(items, target_sub_menu_id) do
    Enum.find_value(items, fn item ->
      case item do
        {:sub_menu, label, sub_items} ->
          sub_menu_id = "submenu_#{String.downcase(String.replace(label, " ", "_"))}"
          if sub_menu_id == target_sub_menu_id do
            # Found it! Return the items
            sub_items
          else
            # Search deeper
            search_items_for_sub_menu(sub_items, target_sub_menu_id)
          end
        _ ->
          nil
      end
    end)
  end

  @doc """
  Recursively close a sub-menu and all its children.
  Removes the sub_menu_id and any entries where sub_menu_id is a key (its children).
  """
  defp close_sub_menu_and_children(active_sub_menus, sub_menu_id) do
    # Find all children of this sub-menu (entries where this sub_menu_id is a key)
    children = Map.get(active_sub_menus, sub_menu_id)

    # Recursively close children first
    active_sub_menus = if children do
      close_sub_menu_and_children(active_sub_menus, children)
    else
      active_sub_menus
    end

    # Remove this sub-menu from the map (both as a value and as a key)
    active_sub_menus
    |> Enum.reject(fn {_k, v} -> v == sub_menu_id end)
    |> Enum.into(%{})
    |> Map.delete(sub_menu_id)
  end

  defp pass_disabled({true, {_item_id, :disabled}}), do: {true, nil}
  defp pass_disabled(hit), do: hit
end
