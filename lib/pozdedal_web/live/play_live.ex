defmodule PozdedalWeb.PlayLive do
  @moduledoc """
  Local hot-seat play: 2–4 players share one screen. The game is kept in
  `Pozdedal.HotSeat` under the id in the URL, so a reload resumes it. Between
  turns a curtain hides the hands until the next player reveals theirs.
  """

  use PozdedalWeb, :live_view

  alias Pozdedal.{Catalog, HotSeat}
  alias Pozdedal.Engine.{Board, Card, CardSetFile, Game}

  @tile 100
  @gap 4

  @impl true
  def mount(params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Play",
       game: nil,
       game_id: nil,
       seed: parse_seed(params["seed"]),
       sets: card_sets(),
       setup_form: to_form(%{"p1" => "", "p2" => "", "p3" => "", "p4" => ""}, as: :setup)
     )}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    cond do
      socket.assigns.game_id == id ->
        {:noreply, socket}

      match?({:ok, _}, HotSeat.fetch(id)) ->
        {:ok, game} = HotSeat.fetch(id)
        {:noreply, socket |> assign(game: game, game_id: id) |> new_turn()}

      true ->
        {:noreply,
         socket
         |> put_flash(:error, "That game no longer exists.")
         |> push_navigate(to: ~p"/")}
    end
  end

  def handle_params(_params, _uri, socket),
    do: {:noreply, assign(socket, game: nil, game_id: nil)}

  defp parse_seed(nil), do: nil

  defp parse_seed(seed) do
    case Integer.parse(seed) do
      {n, ""} -> n
      _ -> nil
    end
  end

  # {label, cards} for every set in the database, or the bundled file as a fallback.
  defp card_sets do
    case Catalog.list_card_sets!() do
      [] ->
        {:ok, %{name: name, cards: cards}} = CardSetFile.load(CardSetFile.original_path())
        [{name, cards}]

      sets ->
        Enum.map(sets, &{&1.name, &1})
    end
  end

  # -- setup ------------------------------------------------------------------

  @impl true
  def handle_event("validate", %{"setup" => params}, socket),
    do: {:noreply, assign(socket, setup_form: to_form(params, as: :setup))}

  def handle_event("start", %{"setup" => params}, socket) do
    names =
      for key <- ~w(p1 p2 p3 p4),
          name = String.trim(params[key] || ""),
          name != "",
          do: name

    cond do
      length(names) < 2 ->
        {:noreply, put_flash(socket, :error, "Enter at least two player names.")}

      length(Enum.uniq(names)) != length(names) ->
        {:noreply, put_flash(socket, :error, "Player names must differ.")}

      true ->
        {_name, source} = Enum.at(socket.assigns.sets, set_index(params, socket))
        cards = if is_list(source), do: source, else: Catalog.engine_cards(source)

        case Game.new(names, cards, seed: socket.assigns.seed) do
          {:ok, game} ->
            id = HotSeat.create(game)

            {:noreply,
             socket
             |> clear_flash()
             |> assign(game: game, game_id: id)
             |> new_turn()
             |> push_patch(to: ~p"/play/#{id}")}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Cannot start: #{inspect(reason)}")}
        end
    end
  end

  # -- turn -------------------------------------------------------------------

  def handle_event("reveal", _params, socket), do: {:noreply, assign(socket, revealed?: true)}

  def handle_event("select", %{"id" => id}, socket) do
    selected = if socket.assigns.selected == id, do: nil, else: id
    {:noreply, socket |> assign(selected: selected) |> clear_flash()}
  end

  def handle_event("rotate", params, socket) do
    step = if params["dir"] == "left", do: 3, else: 1
    {:noreply, assign(socket, rotation: rem(socket.assigns.rotation + step, 4))}
  end

  def handle_event("key", %{"key" => key}, socket) when key in ["r", "R"],
    do: handle_event("rotate", %{"dir" => if(key == "R", do: "left", else: "right")}, socket)

  def handle_event("key", _params, socket), do: {:noreply, socket}

  def handle_event("lay", %{"col" => col, "row" => row}, socket) do
    %{game: game, selected: id, rotation: rotation} = socket.assigns
    pos = {String.to_integer(col), String.to_integer(row)}

    with %Card{} = card <- id && hand_card(game, id),
         {:ok, game} <- Game.lay(game, Game.current_player(game), card.id, pos, rotation) do
      {:noreply,
       socket
       |> clear_flash()
       |> put_game(game)
       |> assign(selected: nil, rotation: 0, targets: [])}
    else
      nil -> {:noreply, put_flash(socket, :error, "Pick a card from your hand first.")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, explain(reason))}
    end
  end

  def handle_event("target", %{"col" => col, "row" => row}, socket) do
    pos = {String.to_integer(col), String.to_integer(row)}
    targets = socket.assigns.targets

    targets = if pos in targets, do: List.delete(targets, pos), else: targets ++ [pos]
    {:noreply, socket |> clear_flash() |> assign(targets: targets)}
  end

  def handle_event("harvest", _params, socket) do
    %{game: game, targets: targets} = socket.assigns
    player = Game.current_player(game)

    case Game.harvest(game, player, targets) do
      {:ok, game} ->
        socket
        |> put_game(game)
        |> put_flash(:info, "#{player} harvested #{length(targets)} card(s).")
        |> new_turn()
        |> then(&{:noreply, &1})

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, explain(reason))}
    end
  end

  def handle_event("end_turn", _params, socket), do: finish(socket, &Game.end_turn/2)
  def handle_event("pass", _params, socket), do: finish(socket, &Game.pass/2)

  def handle_event("new_game", _params, socket),
    do: {:noreply, socket |> clear_flash() |> push_patch(to: ~p"/")}

  defp finish(socket, action) do
    game = socket.assigns.game

    case action.(game, Game.current_player(game)) do
      {:ok, game} -> {:noreply, socket |> clear_flash() |> put_game(game) |> new_turn()}
      {:error, reason} -> {:noreply, put_flash(socket, :error, explain(reason))}
    end
  end

  defp put_game(socket, game) do
    :ok = HotSeat.put(socket.assigns.game_id, game)
    assign(socket, game: game)
  end

  defp new_turn(socket),
    do: assign(socket, revealed?: false, selected: nil, rotation: 0, targets: [])

  defp set_index(params, socket) do
    case Integer.parse(params["set"] || "0") do
      {i, ""} when i in 0..(length(socket.assigns.sets) - 1)//1 -> i
      _ -> 0
    end
  end

  defp hand_card(game, id) do
    Enum.find(game.hands[Game.current_player(game)], &(to_string(&1.id) == id))
  end

  @doc false
  def explain(:occupied), do: "That spot is taken."
  def explain(:not_adjacent), do: "A card must touch the board along a side."
  def explain(:no_path_connection), do: "At least one path must continue into a neighbour."
  def explain(:has_legal_move), do: "You can still lay a card, so you cannot pass."
  def explain(:no_targets), do: "Select the cards you want to harvest first."
  def explain(:cannot_take_laid_card), do: "You cannot harvest the card you just laid."
  def explain({:not_on_board, _}), do: "That card is not on the board."

  def explain(:no_common_treasure),
    do: "All selected cards must show the same treasure as one on the card you laid."

  def explain({:unreachable, {col, row}}),
    do: "No path leads from your card's treasure to the card at (#{col}, #{row})."

  def explain(:breaks_clump), do: "Taking these cards would split the board in two."
  def explain(:not_your_turn), do: "It is not your turn."
  def explain(:wrong_phase), do: "That move is not possible now."
  def explain(:game_over), do: "The game is over."
  def explain(other), do: "Not allowed: #{inspect(other)}"

  # -- view helpers -----------------------------------------------------------

  # Laid cards plus, while laying, the empty spots a card may go to.
  defp board_view(assigns) do
    %{game: game, selected: id, rotation: rotation} = assigns
    laying? = game.phase == :lay and assigns.revealed? and game.status == :playing
    frontier = Board.frontier(game.board)

    preview =
      with true <- laying?,
           %Card{} = card <- id && hand_card(game, id),
           do: Card.rotate(card, rotation),
           else: (_ -> nil)

    legal =
      for pos <- frontier,
          preview,
          match?({:ok, _}, Board.place(game.board, pos, preview, 0)),
          into: MapSet.new(),
          do: pos

    spots = Board.positions(game.board) ++ frontier
    {cols, rows} = Enum.unzip(spots)
    {min_c, max_c} = Enum.min_max(cols)
    {min_r, max_r} = Enum.min_max(rows)

    place = fn {c, r} -> {(c - min_c) * (@tile + @gap), (r - min_r) * (@tile + @gap)} end

    %{
      width: (max_c - min_c + 1) * (@tile + @gap) - @gap,
      height: (max_r - min_r + 1) * (@tile + @gap) - @gap,
      tiles:
        for {pos, card} <- Enum.sort(game.board.tiles) do
          {x, y} = place.(pos)
          %{pos: pos, card: card, x: x, y: y}
        end,
      slots:
        for pos <- frontier, laying? do
          {x, y} = place.(pos)
          %{pos: pos, x: x, y: y, legal?: MapSet.member?(legal, pos)}
        end,
      size: @tile,
      preview: preview
    }
  end

  defp can_lay_any?(game), do: Game.can_lay?(game, Game.current_player(game))

  defp playable?(game, card) do
    game.phase == :lay and Board.legal_placements(game.board, card) != []
  end

  # -- render -----------------------------------------------------------------

  @impl true
  def render(%{game: nil} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-md space-y-6">
        <div>
          <h1 class="text-3xl font-bold tracking-tight">New game</h1>
          <p class="text-base-content/70">
            Hot-seat: everyone plays on this screen, taking turns.
          </p>
        </div>

        <.form for={@setup_form} id="setup-form" phx-change="validate" phx-submit="start">
          <.input
            :for={n <- 1..4}
            field={@setup_form[:"p#{n}"]}
            label={"Player #{n}" <> if(n > 2, do: " (optional)", else: "")}
            placeholder="Name"
            autocomplete="off"
          />
          <.input
            :if={length(@sets) > 1}
            field={@setup_form[:set]}
            type="select"
            label="Card set"
            options={@sets |> Enum.with_index() |> Enum.map(fn {{name, _}, i} -> {name, i} end)}
          />
          <button id="start-game" class="btn btn-primary w-full mt-2">Start</button>
        </.form>
      </div>
    </Layouts.app>
    """
  end

  def render(assigns) do
    assigns =
      assign(assigns,
        player: Game.current_player(assigns.game),
        board: board_view(assigns),
        scores: Game.scores(assigns.game)
      )

    ~H"""
    <Layouts.app flash={@flash}>
      <div id="play" phx-window-keyup="key" class="space-y-4">
        <.scoreboard game={@game} scores={@scores} player={@player} />

        <.board_svg
          board={@board}
          game={@game}
          targets={@targets}
          harvesting?={@game.phase == :harvest and @game.status == :playing}
          selected?={@selected != nil}
        />

        <%= cond do %>
          <% @game.status == :finished -> %>
            <.game_over game={@game} scores={@scores} />
          <% not @revealed? -> %>
            <div id="curtain" class="rounded-2xl bg-base-200 p-6 text-center space-y-3">
              <p class="text-lg">
                Pass the screen to <strong>{@player}</strong>.
              </p>
              <button id="reveal" phx-click="reveal" class="btn btn-primary">
                Show {@player}'s hand
              </button>
            </div>
          <% @game.phase == :lay -> %>
            <.hand_panel game={@game} player={@player} selected={@selected} rotation={@rotation} />
          <% true -> %>
            <div id="harvest-panel" class="rounded-2xl bg-base-200 p-4 space-y-3">
              <p>
                Click cards on the board that share a treasure with the card you laid
                (ringed in blue) and that a path reaches, then harvest them.
              </p>
              <div class="flex flex-wrap gap-2">
                <button
                  id="harvest"
                  phx-click="harvest"
                  class="btn btn-primary"
                  disabled={@targets == []}
                >
                  Harvest {length(@targets)} card(s)
                </button>
                <button id="end-turn" phx-click="end_turn" class="btn btn-ghost">
                  End turn without harvesting
                </button>
              </div>
            </div>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  attr :game, Game, required: true
  attr :scores, :map, required: true
  attr :player, :any, required: true

  defp scoreboard(assigns) do
    ~H"""
    <div id="scoreboard" class="flex flex-wrap items-center gap-2">
      <div
        :for={p <- @game.players}
        id={"score-#{p}"}
        class={[
          "rounded-full px-4 py-1.5 text-sm transition",
          if(p == @player and @game.status == :playing,
            do: "bg-primary text-primary-content shadow",
            else: "bg-base-200"
          )
        ]}
      >
        <span class="font-semibold">{p}</span>
        <span class="opacity-80">· {@scores[p]} harvested · {length(@game.hands[p])} in hand</span>
      </div>
      <div id="deck-count" class="ml-auto text-sm text-base-content/70">
        <.icon name="hero-square-3-stack-3d" class="size-4" /> {length(@game.deck)} in deck
      </div>
    </div>
    """
  end

  attr :board, :map, required: true
  attr :game, Game, required: true
  attr :targets, :list, required: true
  attr :harvesting?, :boolean, required: true
  attr :selected?, :boolean, required: true

  defp board_svg(assigns) do
    ~H"""
    <div class="overflow-auto rounded-2xl bg-base-300/60 p-4">
      <svg
        id="board"
        viewBox={"-6 -6 #{@board.width + 12} #{@board.height + 12}"}
        class="mx-auto block max-h-[60vh] w-full"
        style={"max-width: #{(@board.width + 12) * 1.6}px"}
      >
        <g :for={slot <- @board.slots} class="group">
          <.card_svg
            :if={slot.legal? and @board.preview}
            card={@board.preview}
            x={slot.x}
            y={slot.y}
            width={@board.size}
            height={@board.size}
            class="pointer-events-none opacity-0 transition-opacity group-hover:opacity-70"
          />
          <rect
            id={"slot-#{elem(slot.pos, 0)}-#{elem(slot.pos, 1)}"}
            x={slot.x + 2}
            y={slot.y + 2}
            width={@board.size - 4}
            height={@board.size - 4}
            rx="8"
            class={
              if slot.legal?,
                do:
                  "slot-legal fill-emerald-400/25 stroke-emerald-500 cursor-pointer group-hover:fill-transparent",
                else: "fill-transparent stroke-base-content/20"
            }
            stroke-width="2"
            stroke-dasharray="6 5"
            phx-click={slot.legal? && "lay"}
            phx-value-col={elem(slot.pos, 0)}
            phx-value-row={elem(slot.pos, 1)}
          />
        </g>
        <g :for={tile <- @board.tiles}>
          <.card_svg
            card={tile.card}
            x={tile.x}
            y={tile.y}
            width={@board.size}
            height={@board.size}
          />
          <rect
            :if={tile.pos == @game.laid_pos}
            x={tile.x - 2}
            y={tile.y - 2}
            width={@board.size + 4}
            height={@board.size + 4}
            rx="8"
            fill="none"
            class="stroke-sky-500"
            stroke-width="4"
          />
          <rect
            :if={tile.pos in @targets}
            id={"target-#{elem(tile.pos, 0)}-#{elem(tile.pos, 1)}"}
            x={tile.x}
            y={tile.y}
            width={@board.size}
            height={@board.size}
            rx="6"
            class="fill-amber-400/35 stroke-amber-500"
            stroke-width="4"
          />
          <rect
            :if={@harvesting? and tile.pos != @game.laid_pos}
            id={"tile-#{elem(tile.pos, 0)}-#{elem(tile.pos, 1)}"}
            x={tile.x}
            y={tile.y}
            width={@board.size}
            height={@board.size}
            rx="6"
            class="fill-transparent cursor-pointer hover:fill-amber-300/20"
            phx-click="target"
            phx-value-col={elem(tile.pos, 0)}
            phx-value-row={elem(tile.pos, 1)}
          />
        </g>
      </svg>
    </div>
    """
  end

  attr :game, Game, required: true
  attr :player, :any, required: true
  attr :selected, :string, default: nil
  attr :rotation, :integer, required: true

  defp hand_panel(assigns) do
    ~H"""
    <div id="hand-panel" class="rounded-2xl bg-base-200 p-4 space-y-3">
      <div class="flex flex-wrap items-center gap-2">
        <h2 class="font-semibold">{@player}'s hand</h2>
        <span class="text-sm text-base-content/70">
          Pick a card, rotate it (<kbd class="kbd kbd-xs">R</kbd>), then click a green spot.
        </span>
      </div>

      <div class="flex flex-wrap items-end gap-4">
        <button
          :for={card <- @game.hands[@player]}
          id={"hand-#{card.id}"}
          phx-click="select"
          phx-value-id={card.id}
          class={[
            "relative rounded-xl p-1 transition hover:-translate-y-1",
            to_string(card.id) == @selected && "ring-4 ring-emerald-500 -translate-y-1",
            not playable?(@game, card) && "opacity-50"
          ]}
          title={if playable?(@game, card), do: nil, else: "This card fits nowhere"}
        >
          <.card_svg
            card={if to_string(card.id) == @selected, do: Card.rotate(card, @rotation), else: card}
            class="size-28 sm:size-32 drop-shadow"
          />
        </button>

        <div :if={@selected} class="flex gap-1">
          <button
            id="rotate-left"
            phx-click="rotate"
            phx-value-dir="left"
            class="btn btn-sm btn-ghost"
            title="Rotate left (Shift+R)"
          >
            <.icon name="hero-arrow-uturn-left" class="size-4" />
          </button>
          <button
            id="rotate-right"
            phx-click="rotate"
            phx-value-dir="right"
            class="btn btn-sm btn-ghost"
            title="Rotate right (R)"
          >
            <.icon name="hero-arrow-uturn-right" class="size-4" />
          </button>
        </div>

        <button
          :if={not can_lay_any?(@game)}
          id="pass"
          phx-click="pass"
          class="btn btn-warning ml-auto"
        >
          No card fits: pass
        </button>
      </div>
    </div>
    """
  end

  attr :game, Game, required: true
  attr :scores, :map, required: true

  defp game_over(assigns) do
    assigns = assign(assigns, winners: Game.winners(assigns.game))

    ~H"""
    <div id="game-over" class="rounded-2xl bg-base-200 p-6 text-center space-y-3">
      <h2 class="text-2xl font-bold">
        <%= case @winners do %>
          <% [w] -> %>
            {w} wins!
          <% ws -> %>
            Shared win: {Enum.join(ws, ", ")}
        <% end %>
      </h2>
      <ol class="inline-block text-left">
        <li :for={p <- Enum.sort_by(@game.players, &(-@scores[&1]))}>
          {p}: {@scores[p]} card(s)
        </li>
      </ol>
      <div>
        <button id="new-game" phx-click="new_game" class="btn btn-primary">New game</button>
      </div>
    </div>
    """
  end
end
