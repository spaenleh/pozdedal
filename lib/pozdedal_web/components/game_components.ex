defmodule PozdedalWeb.GameComponents do
  @moduledoc """
  The table shared by hot-seat and online play: board, scoreboard, hand,
  harvest controls and the end screen, plus the per-viewer turn state
  (selected card, rotation, harvest targets).

  A LiveView using these assigns `game` and calls `init_turn/1`; it passes
  board events to `handle_turn_event/3`, which either updates the viewer's
  turn state or returns a move (`t:Pozdedal.Engine.Game.move/0`) to apply.

  It also calls `init_recaps/1` once and `track_move/5` for every move
  played, so the table can show each viewer what the others did since
  their own last turn (the card laid, the cards harvested) and replay it.
  """

  use Phoenix.Component

  import PozdedalWeb.CardComponents
  import PozdedalWeb.CoreComponents, only: [icon: 1, input: 1]

  alias Pozdedal.Engine.{Board, Card, Game, HarvestSearch}

  @tile 100
  @gap 6

  # -- turn state -------------------------------------------------------------

  @doc "Resets the viewer's turn state."
  def init_turn(socket), do: assign(socket, selected: nil, rotation: 0, targets: [])

  @doc """
  Handles a board or hand event for `player`. Returns `{:ui, socket}` when
  only the viewer's turn state changed, `{:move, move}` for a move to apply,
  or `{:error, message}`.
  """
  # Another card (or none) starts upright again.
  def handle_turn_event("select", %{"id" => id}, socket) do
    selected = if socket.assigns.selected == id, do: nil, else: id
    {:ui, assign(socket, selected: selected, rotation: 0)}
  end

  def handle_turn_event("rotate", params, socket) do
    step = if params["dir"] == "left", do: 3, else: 1
    {:ui, assign(socket, rotation: rem(socket.assigns.rotation + step, 4))}
  end

  def handle_turn_event("key", %{"key" => key}, socket) when key in ["r", "R"],
    do: handle_turn_event("rotate", %{"dir" => if(key == "R", do: "left", else: "right")}, socket)

  def handle_turn_event("key", _params, socket), do: {:ui, socket}

  def handle_turn_event("target", params, socket) do
    with {:ok, pos} <- parse_pos(params) do
      targets = socket.assigns.targets
      targets = if pos in targets, do: List.delete(targets, pos), else: targets ++ [pos]
      {:ui, assign(socket, targets: targets)}
    end
  end

  def handle_turn_event("lay", params, socket) do
    %{game: game, selected: id, rotation: rotation} = socket.assigns

    with {:ok, pos} <- parse_pos(params),
         %Card{} = card <- id && hand_card(game, Game.current_player(game), id) do
      {:move, {:lay, card.id, pos, rotation}}
    else
      nil -> {:error, "Pick a card from your hand first."}
      error -> error
    end
  end

  def handle_turn_event("harvest", _params, socket),
    do: {:move, {:harvest, socket.assigns.targets}}

  def handle_turn_event("end_turn", _params, _socket), do: {:move, :end_turn}
  def handle_turn_event("pass", _params, _socket), do: {:move, :pass}
  def handle_turn_event("take_back", _params, _socket), do: {:move, :take_back}

  @turn_events ~w(select rotate key target lay harvest end_turn pass take_back)

  @doc "The events `handle_turn_event/3` handles."
  def turn_events, do: @turn_events

  defp parse_pos(%{"col" => col, "row" => row}) do
    with {c, ""} <- Integer.parse(to_string(col)),
         {r, ""} <- Integer.parse(to_string(row)) do
      {:ok, {c, r}}
    else
      _ -> {:error, "Unknown position."}
    end
  end

  defp parse_pos(_), do: {:error, "Unknown position."}

  defp hand_card(game, player, id),
    do: Enum.find(Map.get(game.hands, player, []), &(to_string(&1.id) == id))

  # -- recaps ----------------------------------------------------------------

  @typedoc """
  What a player did in their latest turn: the card laid (`{pos, card}`, nil
  once taken back), the cards harvested (`{pos, card}` as they lay on the
  board), whether they passed or had a claim refused. `seq` orders recaps.
  """
  @type recap :: %{
          seq: pos_integer(),
          player: Game.player(),
          laid: {Board.pos(), Card.t()} | nil,
          harvested: [{Board.pos(), Card.t()}],
          passed?: boolean(),
          refused?: boolean()
        }

  @doc "Starts with no recaps (a fresh view of the game)."
  def init_recaps(socket), do: assign(socket, recaps: %{}, recap_seq: 0)

  @doc """
  Records `move`, just played by `player`, which turned `old` (nil if
  unknown) into `game`.
  """
  def track_move(socket, old, game, player, move) do
    seq = socket.assigns.recap_seq + 1
    recaps = socket.assigns.recaps
    blank = %{seq: seq, player: player, laid: nil, harvested: [], passed?: false, refused?: false}

    recap =
      case {move, Map.get(recaps, player)} do
        {{:lay, _id, pos, _rot}, _} ->
          %{blank | laid: {pos, Board.at(game.board, pos)}}

        {:pass, _} ->
          %{blank | passed?: true}

        {{:harvest, targets}, %{} = recap} ->
          case game.last_claim do
            {^player, :harvested} ->
              taken = for t <- targets, card = old && Board.at(old.board, t), do: {t, card}
              %{recap | seq: seq, harvested: taken}

            _ ->
              %{recap | seq: seq, refused?: true}
          end

        {:take_back, %{} = recap} ->
          %{recap | seq: seq, laid: nil}

        {_move, recap} ->
          recap
      end

    case recap do
      nil -> socket
      recap -> assign(socket, recaps: Map.put(recaps, player, recap), recap_seq: seq)
    end
  end

  # The recaps `me` has not seen yet: the other players' turns since `me`
  # last laid a card, oldest first. A spectator sees the latest one only.
  defp unseen_recaps(recaps, nil),
    do: recaps |> Map.values() |> Enum.max_by(& &1.seq, fn -> nil end) |> List.wrap()

  defp unseen_recaps(recaps, me) do
    since = get_in(recaps, [me, :seq]) || 0

    recaps
    |> Map.values()
    |> Enum.filter(&(&1.player != me and &1.seq > since))
    |> Enum.sort_by(& &1.seq)
  end

  @doc """
  The flash `{kind, message}` for a harvest claim just played, or `nil`: who
  took how many cards, or in Hard mode why the claim was refused.
  """
  def claim_flash(%Game{last_claim: {player, :harvested}}, names, {:harvest, targets}),
    do: {:info, "#{name(names, player)} harvested #{length(targets)} card(s)."}

  def claim_flash(%Game{last_claim: {player, {:refused, reason}}}, names, {:harvest, _}),
    do: {:error, "Wrong claim by #{name(names, player)}, turn over. " <> explain(reason)}

  def claim_flash(_game, _names, _move), do: nil

  @doc "Puts `claim_flash/3` on the socket, if any."
  def put_claim_flash(socket, game, names, move) do
    case claim_flash(game, names, move) do
      {kind, message} -> Phoenix.LiveView.put_flash(socket, kind, message)
      nil -> socket
    end
  end

  @doc "A sentence explaining why a move was refused."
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
  def explain(:card_not_in_hand), do: "That card is not in your hand."
  def explain(:no_take_back), do: "In Hard mode a laid card stays."
  def explain(:not_your_turn), do: "It is not your turn."
  def explain(:wrong_phase), do: "That move is not possible now."
  def explain(:game_over), do: "The game is over."
  def explain(other), do: "Not allowed: #{inspect(other)}"

  # -- components -------------------------------------------------------------

  @doc """
  The whole table. `me` is the player whose hand is shown and who may act,
  or `nil` for a spectator (or a hot-seat game behind its curtain).
  """
  attr :game, Game, required: true
  attr :me, :any, default: nil
  attr :names, :map, default: %{}, doc: "player => display name"
  attr :bots, :any, default: MapSet.new(), doc: "players the computer plays for"
  attr :selected, :string, default: nil
  attr :rotation, :integer, default: 0
  attr :targets, :list, default: []
  attr :recaps, :map, default: %{}, doc: "player => latest `t:recap/0`"
  slot :panel, doc: "replaces the turn panel (curtain, waiting message…)"
  slot :game_over_actions

  def game_table(assigns) do
    game = assigns.game

    acting? =
      game.status == :playing and assigns.me != nil and Game.current_player(game) == assigns.me

    preview =
      with true <- acting? and game.phase == :lay,
           %Card{} = card <- assigns.selected && hand_card(game, assigns.me, assigns.selected),
           do: Card.rotate(card, assigns.rotation),
           else: (_ -> nil)

    hints =
      if acting? and game.phase == :harvest and game.mode == :easy,
        do: HarvestSearch.harvestable(game.board, game.laid_pos),
        else: MapSet.new()

    unseen = unseen_recaps(assigns.recaps, assigns.me)
    marks = recap_marks(game, List.last(unseen))

    assigns =
      assign(assigns,
        acting?: acting?,
        unseen: unseen,
        marks: marks,
        colors: Map.new(Enum.with_index(game.players), fn {p, i} -> {p, player_color(i)} end),
        board: board_view(game, acting? and game.phase == :lay, preview, marks),
        scores: Game.scores(game),
        hints: hints
      )

    ~H"""
    <div
      id="table"
      phx-window-keyup={@acting? && "key"}
      class="grid gap-4 lg:grid-cols-[15rem_minmax(0,1fr)_21rem] lg:items-start lg:gap-6"
    >
      <.scoreboard
        game={@game}
        scores={@scores}
        names={@names}
        me={@me}
        bots={@bots}
        colors={@colors}
      />

      <.board_svg
        board={@board}
        game={@game}
        targets={@targets}
        hints={@hints}
        marks={@marks}
        harvesting?={@acting? and @game.phase == :harvest}
      />

      <div class="space-y-4">
        <.recap_strip
          :if={@unseen != [] and @game.status == :playing}
          recaps={@unseen}
          game={@game}
          names={@names}
          colors={@colors}
        />

        <%= cond do %>
          <% @game.status == :finished -> %>
            <.game_over game={@game} scores={@scores} names={@names}>
              {render_slot(@game_over_actions)}
            </.game_over>
          <% @panel != [] -> %>
            {render_slot(@panel)}
          <% @acting? and @game.phase == :lay -> %>
            <.hand_panel game={@game} me={@me} selected={@selected} rotation={@rotation} />
          <% @acting? -> %>
            <.harvest_panel targets={@targets} mode={@game.mode} hints={MapSet.size(@hints)} />
          <% @me != nil -> %>
            <.hand_panel
              game={@game}
              me={@me}
              rotation={0}
              waiting_for={name(@names, Game.current_player(@game))}
            />
          <% Game.current_player(@game) in @bots -> %>
            <p id="bot-thinking" class="toy-panel p-4 text-center font-semibold">
              <.icon name="hero-cpu-chip" class="size-5 animate-pulse" />
              {name(@names, Game.current_player(@game))} is thinking…
            </p>
          <% true -> %>
            <p id="spectating" class="toy-panel p-4 text-center font-semibold">
              Watching: it is {name(@names, Game.current_player(@game))}'s turn.
            </p>
        <% end %>
      </div>
    </div>
    """
  end

  @doc "Display name of a player."
  def name(names, player), do: Map.get(names, player, to_string(player))

  @player_colors ~w(#e8833a #3a8fe8 #b05ce0 #2fa86b)

  @doc "The colour of the player in seat `index`."
  def player_color(index), do: Enum.at(@player_colors, rem(index, length(@player_colors)))

  # What the board shows of a recap: the laid card, if it still lies where it
  # was laid, and the harvested cards whose spot is still empty.
  defp recap_marks(_game, nil), do: %{laid: nil, ghosts: [], player: nil, seq: nil}

  defp recap_marks(game, recap) do
    laid =
      with {pos, %Card{id: id}} <- recap.laid,
           %Card{id: ^id} <- Board.at(game.board, pos),
           do: pos,
           else: (_ -> nil)

    ghosts = for {pos, card} <- recap.harvested, Board.at(game.board, pos) == nil, do: {pos, card}
    index = Enum.find_index(game.players, &(&1 == recap.player)) || 0

    %{
      laid: laid,
      ghosts: ghosts,
      color: player_color(index),
      player: recap.player,
      seq: recap.seq
    }
  end

  # Laid cards plus, while laying, the empty spots a card may go to. Bounds
  # always include the frontier so the board does not jump between phases.
  defp board_view(game, laying?, preview, marks) do
    frontier = Board.frontier(game.board)
    ghost_positions = Enum.map(marks.ghosts, &elem(&1, 0))

    legal =
      for pos <- frontier,
          laying? and preview != nil,
          match?({:ok, _}, Board.place(game.board, pos, preview, 0)),
          into: MapSet.new(),
          do: pos

    {cols, rows} = Enum.unzip(Board.positions(game.board) ++ frontier ++ ghost_positions)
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
      ghosts:
        for {pos, card} <- marks.ghosts do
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

  attr :game, Game, required: true
  attr :scores, :map, required: true
  attr :names, :map, required: true
  attr :me, :any, default: nil
  attr :bots, :any, default: MapSet.new()
  attr :colors, :map, required: true

  defp scoreboard(assigns) do
    assigns = assign(assigns, :current, Game.current_player(assigns.game))

    ~H"""
    <div
      id="scoreboard"
      class="flex flex-wrap items-stretch gap-2 lg:flex-col lg:flex-nowrap lg:gap-3"
    >
      <div
        :for={{p, i} <- Enum.with_index(@game.players)}
        id={"score-#{i}"}
        class={[
          "toy-panel toy-panel-sm flex min-w-[6.5rem] flex-1 items-center gap-2 px-2 py-1.5 lg:flex-none lg:gap-3 lg:px-3 lg:py-2.5",
          (p == @current and @game.status == :playing) && "toy-sun is-current"
        ]}
      >
        <span
          class="grid size-7 shrink-0 place-items-center rounded-lg border-[3px] border-[var(--toy-ink)] font-extrabold text-white lg:size-10"
          style={"background: #{@colors[p]}"}
        >
          <%= if p in @bots do %>
            <.icon name="hero-cpu-chip" class="size-5" />
          <% else %>
            {name(@names, p) |> String.first() |> String.upcase()}
          <% end %>
        </span>
        <div class="min-w-0 flex-1 leading-tight">
          <div class="truncate font-extrabold">{name(@names, p)}</div>
          <div class="hidden text-xs font-medium lg:block">
            {if p == @me, do: "you · "}{length(Map.get(@game.hands, p, []))} in hand
          </div>
        </div>
        <div class="text-right leading-none">
          <div id={"points-#{i}"} class="text-xl font-extrabold lg:text-3xl">{@scores[p]}</div>
          <div class="hidden text-[0.65rem] font-bold uppercase tracking-wide lg:block">
            harvested
          </div>
        </div>
      </div>
      <div
        id="deck-count"
        class="flex items-center gap-2 px-1 text-sm font-bold lg:mt-1"
      >
        <span class="inline-block h-7 w-6 rounded-md border-[3px] border-[var(--toy-ink)] bg-success shadow-[2px_2px_0_var(--toy-ink)]" />
        {length(@game.deck)} in deck
      </div>
    </div>
    """
  end

  attr :board, :map, required: true
  attr :game, Game, required: true
  attr :targets, :list, required: true
  attr :hints, :any, default: MapSet.new(), doc: "positions to highlight as harvestable (Easy)"
  attr :marks, :map, required: true, doc: "the latest unseen recap, see `recap_marks/2`"
  attr :harvesting?, :boolean, required: true

  defp board_svg(assigns) do
    ~H"""
    <div class="toy-panel overflow-auto p-3 sm:p-5">
      <svg
        id="board"
        phx-hook=".Board"
        viewBox={"-6 -6 #{@board.width + 12} #{@board.height + 12}"}
        class="mx-auto block max-h-[60vh] w-full lg:max-h-[75vh]"
        style={"max-width: #{(@board.width + 12) * 1.6}px"}
      >
        <g
          :for={ghost <- @board.ghosts}
          id={"ghost-#{@marks.seq}-#{elem(ghost.pos, 0)}-#{elem(ghost.pos, 1)}"}
          class="pz-ghost pointer-events-none"
          data-recap="ghost"
          data-recap-token={"ghost-#{ghost.card.id}"}
        >
          <.card_svg
            card={ghost.card}
            x={ghost.x}
            y={ghost.y}
            width={@board.size}
            height={@board.size}
          />
          <rect
            x={ghost.x + 2}
            y={ghost.y + 2}
            width={@board.size - 4}
            height={@board.size - 4}
            rx="8"
            fill="none"
            stroke={@marks.color}
            stroke-width="3"
            stroke-dasharray="6 5"
          />
        </g>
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
                  "slot-legal fill-[#fff1ec] stroke-primary cursor-pointer group-hover:fill-transparent",
                else: "fill-transparent stroke-base-content/15"
            }
            stroke-width="3"
            stroke-dasharray="6 5"
            phx-click={slot.legal? && "lay"}
            phx-value-col={elem(slot.pos, 0)}
            phx-value-row={elem(slot.pos, 1)}
          />
        </g>
        <g
          :for={tile <- @board.tiles}
          id={"tile-g-#{tile.card.id}"}
          class={tile.pos == @marks.laid && "pz-lay"}
          data-recap={tile.pos == @marks.laid && "lay"}
          data-recap-token={tile.pos == @marks.laid && "lay-#{tile.card.id}"}
        >
          <rect
            x={tile.x + 3}
            y={tile.y + 3}
            width={@board.size}
            height={@board.size}
            rx="6"
            fill="#1b1b2f"
          />
          <.card_svg
            card={tile.card}
            x={tile.x}
            y={tile.y}
            width={@board.size}
            height={@board.size}
          />
          <rect
            :if={tile.pos == @marks.laid}
            id="recap-laid"
            x={tile.x - 2}
            y={tile.y - 2}
            width={@board.size + 4}
            height={@board.size + 4}
            rx="8"
            fill="none"
            stroke={@marks.color}
            stroke-width="5"
            class="pz-ring pointer-events-none"
            data-recap="ring"
            data-recap-token={"ring-#{tile.card.id}"}
          />
          <rect
            :if={tile.pos == @game.laid_pos}
            x={tile.x - 2}
            y={tile.y - 2}
            width={@board.size + 4}
            height={@board.size + 4}
            rx="8"
            fill="none"
            class="stroke-secondary"
            stroke-width="5"
          />
          <rect
            :if={tile.pos in @hints and tile.pos not in @targets}
            id={"hint-#{elem(tile.pos, 0)}-#{elem(tile.pos, 1)}"}
            x={tile.x + 3}
            y={tile.y + 3}
            width={@board.size - 6}
            height={@board.size - 6}
            rx="6"
            fill="none"
            class="stroke-warning animate-pulse pointer-events-none"
            stroke-width="3"
            stroke-dasharray="8 5"
          />
          <rect
            :if={tile.pos in @targets}
            id={"target-#{elem(tile.pos, 0)}-#{elem(tile.pos, 1)}"}
            x={tile.x}
            y={tile.y}
            width={@board.size}
            height={@board.size}
            rx="6"
            class="fill-warning/40 stroke-[#1b1b2f]"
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
      <script :type={Phoenix.LiveView.ColocatedHook} name=".Board">
        // Plays the recap of another player's turn: the laid card drops in, its
        // ring blinks, the harvested cards linger and fade to ghosts. Each piece
        // plays once (LiveView may take board elements out and put them back,
        // which would restart a CSS animation); "pz:replay" plays them again.
        const MOTION = {
          lay: [
            [
              {opacity: 0, transform: "translateY(-40%) scale(1.3) rotate(-8deg)"},
              {opacity: 1, offset: 0.6},
              {opacity: 1, transform: "none"}
            ],
            {duration: 700, easing: "cubic-bezier(0.2, 0.9, 0.3, 1.2)", fill: "backwards"}
          ],
          ring: [
            [{strokeOpacity: 1}, {strokeOpacity: 0.2}, {strokeOpacity: 1}],
            {duration: 700, delay: 500, iterations: 3}
          ],
          ghost: [
            [
              {opacity: 1, transform: "none"},
              {opacity: 1, transform: "scale(1.08)", offset: 0.3},
              {opacity: 0.3, transform: "scale(0.82)"}
            ],
            {duration: 1200, delay: 900, easing: "ease-in", fill: "backwards"}
          ]
        }

        export default {
          mounted() {
            this.played = new Set()
            this.el.addEventListener("pz:replay", () => this.play(true))
            this.play(false)
          },
          updated() { this.play(false) },
          play(again) {
            const still = matchMedia("(prefers-reduced-motion: reduce)").matches
            this.el.querySelectorAll("[data-recap]").forEach(el => {
              const token = el.dataset.recapToken
              if (!again && this.played.has(token)) return
              this.played.add(token)
              if (still) return
              const [frames, options] = MOTION[el.dataset.recap]
              el.getAnimations().forEach(a => a.cancel())
              el.animate(frames, options)
            })
          }
        }
      </script>
    </div>
    """
  end

  attr :game, Game, required: true
  attr :me, :any, required: true
  attr :selected, :string, default: nil
  attr :rotation, :integer, required: true
  attr :waiting_for, :string, default: nil, doc: "set when it is someone else's turn"

  defp hand_panel(assigns) do
    assigns = assign(assigns, :hand, Map.get(assigns.game.hands, assigns.me, []))

    ~H"""
    <div id="hand-panel" class={["toy-panel space-y-3 p-4", !@waiting_for && "toy-sun"]}>
      <div>
        <h2 class="text-xl font-extrabold">{if @waiting_for, do: "Your hand", else: "Your turn!"}</h2>
        <p :if={@waiting_for} id="waiting" class="text-sm font-medium">
          Waiting for {@waiting_for} to play…
        </p>
        <p :if={!@waiting_for} class="text-sm font-medium">
          Pick a card, turn it<span class="hidden lg:inline"> (<kbd class="kbd kbd-xs">R</kbd>)</span>, then tap an orange spot.
        </p>
      </div>

      <div class="flex flex-wrap items-center justify-center gap-4 py-1">
        <p :if={@hand == []} class="font-medium">No cards left.</p>
        <button
          :for={card <- @hand}
          id={"hand-#{card.id}"}
          phx-click={!@waiting_for && "select"}
          phx-value-id={card.id}
          disabled={@waiting_for != nil}
          class={[
            "block rounded-xl transition",
            !@waiting_for && "hover:-translate-y-1 hover:-rotate-2",
            to_string(card.id) == @selected && "-translate-y-1 drop-shadow-[-5px_5px_0_#ff6b4a]",
            !@waiting_for && not playable?(@game, card) && "opacity-50"
          ]}
          title={if @waiting_for || playable?(@game, card), do: nil, else: "This card fits nowhere"}
        >
          <.card_svg
            card={if to_string(card.id) == @selected, do: Card.rotate(card, @rotation), else: card}
            class={[
              "transition-transform",
              if(to_string(card.id) == @selected,
                do: "size-32 sm:size-36",
                else: "size-24 sm:size-28"
              )
            ]}
          />
        </button>
      </div>

      <div :if={@selected} class="grid grid-cols-2 gap-3">
        <button
          id="rotate-left"
          phx-click="rotate"
          phx-value-dir="left"
          class="btn btn-primary h-14 text-base"
          title="Turn left (Shift+R)"
        >
          <.icon name="hero-arrow-uturn-left" class="size-6" /> Turn
        </button>
        <button
          id="rotate-right"
          phx-click="rotate"
          phx-value-dir="right"
          class="btn btn-primary h-14 text-base"
          title="Turn right (R)"
        >
          Turn <.icon name="hero-arrow-uturn-right" class="size-6" />
        </button>
      </div>

      <button
        :if={!@waiting_for and not Game.can_lay?(@game, @me)}
        id="pass"
        phx-click="pass"
        class="btn btn-warning w-full"
      >
        No card fits: pass
      </button>
    </div>
    """
  end

  defp playable?(game, card),
    do: game.phase == :lay and Board.legal_placements(game.board, card) != []

  attr :targets, :list, required: true
  attr :mode, :atom, required: true
  attr :hints, :integer, default: 0

  defp harvest_panel(assigns) do
    ~H"""
    <div id="harvest-panel" class="toy-panel toy-sun space-y-3 p-4">
      <h2 class="text-xl font-extrabold">Harvest time</h2>
      <p class="text-sm font-medium">
        Click cards on the board that share a treasure with the card you laid
        (ringed in blue) and that a path reaches, then harvest them.
      </p>
      <p :if={@mode == :easy} id="easy-hint" class="text-sm font-medium">
        <%= if @hints == 0 do %>
          Nothing can be harvested this turn.
        <% else %>
          Dashed outlines show the {@hints} card(s) you could take.
        <% end %>
      </p>
      <p :if={@mode == :hard} id="hard-warning" class="text-sm font-bold text-error">
        Hard mode: a wrong claim ends your turn.
      </p>
      <div class="flex flex-wrap gap-2">
        <button
          id="harvest"
          phx-click="harvest"
          class="btn btn-primary h-12 w-full"
          disabled={@targets == []}
        >
          Harvest {length(@targets)} card(s)
        </button>
        <button id="end-turn" phx-click="end_turn" class="btn flex-1">
          End turn without harvesting
        </button>
        <button
          :if={@mode != :hard}
          id="take-back"
          phx-click="take_back"
          class="btn btn-ghost"
          title="Pick the card up again and lay it elsewhere"
        >
          <.icon name="hero-arrow-uturn-left" class="size-4" /> Take back the card
        </button>
      </div>
    </div>
    """
  end

  @doc """
  The variant fields of a setup form (`Pozdedal.Settings`). `settings` is the
  parsed current value, used to show the generator fields only when needed.
  """
  attr :form, Phoenix.HTML.Form, required: true
  attr :settings, Pozdedal.Settings, required: true
  slot :set_picker, doc: "shown when playing with a card set"

  def settings_fields(assigns) do
    ~H"""
    <fieldset id="settings-fields" class="space-y-1">
      <div class="grid grid-cols-2 gap-x-3">
        <.input
          field={@form[:deck]}
          type="select"
          label="Cards"
          value={@settings.deck}
          options={[{"A card set", "set"}, {"Random cards", "generated"}]}
        />
        <.input
          field={@form[:hand_size]}
          type="select"
          label="Hand size"
          value={@settings.hand_size}
          options={Enum.map(Pozdedal.Settings.hand_sizes(), &{"#{&1} card(s)", &1})}
        />
      </div>
      {if @settings.deck == :set, do: render_slot(@set_picker)}
      <div :if={@settings.deck == :generated} id="generator-fields" class="grid grid-cols-3 gap-x-3">
        <.input
          field={@form[:card_count]}
          type="select"
          label="Cards in the game"
          value={@settings.card_count}
          options={Pozdedal.Settings.card_counts()}
        />
        <.input
          field={@form[:treasures]}
          type="select"
          label="Treasures per card"
          value={@settings.treasures}
          options={Pozdedal.Settings.treasure_counts()}
        />
        <.input
          field={@form[:kinds]}
          type="select"
          label="Treasure kinds"
          value={@settings.kinds}
          options={Pozdedal.Settings.kind_counts()}
        />
      </div>
      <.input
        field={@form[:bot_level]}
        type="select"
        label="Bot level"
        value={@settings.bot_level}
        options={
          Enum.map(Pozdedal.Engine.Bot.levels(), fn l ->
            {"#{Pozdedal.Settings.bot_level_label(l)}: #{Pozdedal.Settings.bot_level_help(l)}", l}
          end)
        }
      />
      <.input
        field={@form[:mode]}
        type="select"
        label="Mode"
        value={@settings.mode}
        options={
          Enum.map(Pozdedal.Settings.modes(), fn m ->
            {"#{Pozdedal.Settings.mode_label(m)}: #{Pozdedal.Settings.mode_help(m)}", m}
          end)
        }
      />
    </fieldset>
    """
  end

  attr :recaps, :list, required: true
  attr :game, Game, required: true
  attr :names, :map, required: true
  attr :colors, :map, required: true

  defp recap_strip(assigns) do
    ~H"""
    <div
      id="recaps"
      class="toy-panel toy-sky flex flex-wrap items-center gap-x-5 gap-y-2 px-4 py-3 text-sm font-semibold"
    >
      <div :for={r <- @recaps} id={"recap-#{r.seq}"} class="flex flex-wrap items-center gap-1.5">
        <span
          class="inline-block size-3 rounded-full border-2 border-[var(--toy-ink)]"
          style={"background: #{@colors[r.player]}"}
        />
        <span class="font-extrabold">{name(@names, r.player)}</span>
        <%= cond do %>
          <% r.passed? -> %>
            <span>passed: no card fit</span>
          <% r.laid == nil -> %>
            <span>took the card back…</span>
          <% true -> %>
            <span>laid</span>
            <.card_svg card={elem(r.laid, 1)} class="size-10" />
            <%= cond do %>
              <% r.harvested != [] -> %>
                <span>and took</span>
                <.card_svg
                  :for={{_pos, card} <- r.harvested}
                  card={card}
                  class="size-10"
                />
              <% r.refused? -> %>
                <span class="text-error">and made a wrong claim</span>
              <% Game.current_player(@game) == r.player and @game.phase == :harvest -> %>
                <span class="animate-pulse">and is harvesting…</span>
              <% true -> %>
                <span>and took nothing</span>
            <% end %>
        <% end %>
      </div>
      <button
        id="replay"
        type="button"
        phx-click={Phoenix.LiveView.JS.dispatch("pz:replay", to: "#board")}
        class="btn btn-secondary w-full"
        title="Play the last move again on the board"
      >
        <.icon name="hero-play" class="size-5" /> Watch it again
      </button>
    </div>
    """
  end

  attr :game, Game, required: true
  attr :scores, :map, required: true
  attr :names, :map, required: true
  slot :inner_block

  defp game_over(assigns) do
    assigns = assign(assigns, winners: Game.winners(assigns.game))

    ~H"""
    <div id="game-over" class="toy-panel toy-sun space-y-3 p-6 text-center">
      <h2 class="text-3xl font-extrabold">
        <%= case @winners do %>
          <% [w] -> %>
            {name(@names, w)} wins!
          <% ws -> %>
            Shared win: {Enum.map_join(ws, ", ", &name(@names, &1))}
        <% end %>
      </h2>
      <ol class="inline-block text-left">
        <li :for={p <- Enum.sort_by(@game.players, &(-@scores[&1]))}>
          {name(@names, p)}: {@scores[p]} card(s)
        </li>
      </ol>
      <div>{render_slot(@inner_block)}</div>
    </div>
    """
  end
end
