defmodule PozdedalWeb.PlayLive do
  @moduledoc """
  Local hot-seat play: 2–4 players share one screen, any of them may be a
  bot. The game is kept in `Pozdedal.HotSeat` under the id in the URL, so a
  reload resumes it. Between the turns of different people a curtain hides
  the hands until the next player reveals theirs; with a single person at
  the screen there is nothing to hide.
  """

  use PozdedalWeb, :live_view

  import PozdedalWeb.GameComponents

  alias Pozdedal.{Catalog, HotSeat, Settings}
  alias Pozdedal.Engine.{Bot, CardSetFile, Game}
  alias Pozdedal.Play.Server

  @seats 1..4

  @impl true
  def mount(params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Hot-seat game",
       game: nil,
       game_id: nil,
       bots: MapSet.new(),
       bot_level: :casual,
       step: 0,
       seed: parse_seed(params["seed"]),
       sets: card_sets()
     )
     |> assign_setup(%{})}
  end

  defp assign_setup(socket, params) do
    assign(socket,
      setup_form: to_form(params, as: :setup),
      settings: Settings.parse(params)
    )
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    cond do
      socket.assigns.game_id == id ->
        {:noreply, socket}

      match?({:ok, _}, HotSeat.fetch(id)) ->
        {:ok, %{game: game, bots: bots} = entry} = HotSeat.fetch(id)

        {:noreply,
         socket
         |> assign(game: game, game_id: id, bots: bots, bot_level: entry.bot_level)
         |> init_recaps()
         |> new_turn()
         |> schedule_bot()}

      true ->
        {:noreply,
         socket
         |> put_flash(:error, "That game no longer exists.")
         |> push_navigate(to: ~p"/local")}
    end
  end

  def handle_params(_params, _uri, socket),
    do: {:noreply, assign(socket, game: nil, game_id: nil, bots: MapSet.new())}

  @doc false
  def parse_seed(nil), do: nil

  def parse_seed(seed) do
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
    do: {:noreply, assign_setup(socket, params)}

  def handle_event("start", %{"setup" => params}, socket) do
    seats =
      for n <- @seats,
          seat = {String.trim(params["p#{n}"] || ""), params["b#{n}"] == "true"},
          match?({name, bot?} when name != "" or bot?, seat),
          do: seat

    seats = name_bots(seats)
    names = Enum.map(seats, &elem(&1, 0))

    cond do
      length(seats) < 2 ->
        {:noreply, put_flash(socket, :error, "Enter at least two player names.")}

      Enum.all?(seats, &elem(&1, 1)) ->
        {:noreply, put_flash(socket, :error, "At least one player must be a person.")}

      length(Enum.uniq(names)) != length(names) ->
        {:noreply, put_flash(socket, :error, "Player names must differ.")}

      true ->
        start_game(socket, params, seats)
    end
  end

  # -- turn -------------------------------------------------------------------

  def handle_event("reveal", _params, socket), do: {:noreply, assign(socket, revealed?: true)}

  def handle_event("new_game", _params, socket),
    do: {:noreply, socket |> clear_flash() |> push_patch(to: ~p"/local")}

  def handle_event(event, params, socket) do
    if socket.assigns.game && Game.current_player(socket.assigns.game) in socket.assigns.bots do
      {:noreply, socket}
    else
      case handle_turn_event(event, params, socket) do
        {:ui, socket} -> {:noreply, clear_flash(socket)}
        {:move, move} -> {:noreply, play(socket, move)}
        {:error, message} -> {:noreply, put_flash(socket, :error, message)}
      end
    end
  end

  @impl true
  def handle_info({:bot_move, step}, %{assigns: %{step: step, game: %Game{} = game}} = socket) do
    bot = Game.current_player(game)

    if game.status == :playing and bot in socket.assigns.bots,
      do: {:noreply, play(socket, Bot.choose(game, bot, level: socket.assigns.bot_level))},
      else: {:noreply, socket}
  end

  def handle_info({:bot_move, _stale}, socket), do: {:noreply, socket}

  # Unnamed bots become "Bot 1", "Bot 2"…, skipping names already taken.
  defp name_bots(seats) do
    taken = for {name, _} <- seats, name != "", do: name

    {named, _} =
      Enum.map_reduce(seats, taken, fn
        {"", true}, taken ->
          name = Enum.find(Enum.map(1..8, &"Bot #{&1}"), &(&1 not in taken))
          {{name, true}, [name | taken]}

        seat, taken ->
          {seat, taken}
      end)

    named
  end

  defp start_game(socket, params, seats) do
    settings = Settings.parse(params)
    seed = socket.assigns.seed || :rand.uniform(1_000_000_000)
    {_name, source} = Enum.at(socket.assigns.sets, set_index(params, socket))
    set_cards = if is_list(source), do: source, else: Catalog.engine_cards(source)
    cards = Settings.cards(settings, seed, set_cards)
    names = Enum.map(seats, &elem(&1, 0))
    bots = for {name, true} <- seats, into: MapSet.new(), do: name

    case Game.new(names, cards, [seed: seed] ++ Settings.game_opts(settings)) do
      {:ok, game} ->
        id = HotSeat.create(game, bots, settings.bot_level)

        {:noreply,
         socket
         |> clear_flash()
         |> assign(game: game, game_id: id, bots: bots, bot_level: settings.bot_level)
         |> init_recaps()
         |> new_turn()
         |> schedule_bot()
         |> push_patch(to: ~p"/local/#{id}")}

      {:error, :not_enough_cards} ->
        {:noreply, put_flash(socket, :error, "Not enough cards for that many hands.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Cannot start: #{inspect(reason)}")}
    end
  end

  defp play(socket, move) do
    game = socket.assigns.game
    player = Game.current_player(game)

    case Game.play(game, player, move) do
      {:ok, new_game} ->
        :ok = HotSeat.put(socket.assigns.game_id, new_game)

        socket =
          socket
          |> clear_flash()
          |> assign(game: new_game, step: socket.assigns.step + 1)
          |> track_move(game, new_game, player, move)
          |> init_turn()
          |> put_claim_flash(new_game, %{}, move)

        socket =
          if Game.current_player(new_game) == player and new_game.status == :playing,
            do: socket,
            else: new_turn(socket)

        schedule_bot(socket)

      {:error, reason} ->
        put_flash(socket, :error, explain(reason))
    end
  end

  # The curtain only matters when several people share the screen.
  defp new_turn(socket) do
    socket
    |> assign(revealed?: length(humans(socket.assigns)) <= 1)
    |> init_turn()
  end

  defp humans(%{game: game, bots: bots}), do: Enum.reject(game.players, &(&1 in bots))

  defp schedule_bot(%{assigns: %{game: %Game{status: :playing} = game}} = socket) do
    if connected?(socket) and Game.current_player(game) in socket.assigns.bots,
      do: Process.send_after(self(), {:bot_move, socket.assigns.step}, Server.bot_delay())

    socket
  end

  defp schedule_bot(socket), do: socket

  defp set_index(params, socket) do
    case Integer.parse(params["set"] || "0") do
      {i, ""} when i in 0..(length(socket.assigns.sets) - 1)//1 -> i
      _ -> 0
    end
  end

  # Whose hand the table shows: the current person once revealed, else the
  # only person at the screen, else nobody.
  defp viewer(assigns) do
    player = Game.current_player(assigns.game)

    cond do
      player not in assigns.bots -> if assigns.revealed?, do: player
      match?([_], humans(assigns)) -> hd(humans(assigns))
      true -> nil
    end
  end

  # -- render -----------------------------------------------------------------

  @impl true
  def render(%{game: nil} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-md space-y-6">
        <div>
          <h1 class="text-3xl font-bold tracking-tight">Hot-seat game</h1>
          <p class="text-base-content/70">
            Everyone plays on this screen, taking turns. Tick "bot" to let the computer play a seat.
          </p>
        </div>

        <.form for={@setup_form} id="setup-form" phx-change="validate" phx-submit="start">
          <div :for={n <- 1..4} class="flex items-end gap-3">
            <div class="flex-1">
              <.input
                field={@setup_form[:"p#{n}"]}
                label={"Player #{n}" <> if(n > 2, do: " (optional)", else: "")}
                placeholder={
                  if @setup_form[:"b#{n}"].value == "true", do: "Bot (name optional)", else: "Name"
                }
                autocomplete="off"
              />
            </div>
            <div class="pb-2">
              <.input field={@setup_form[:"b#{n}"]} type="checkbox" label="bot" />
            </div>
          </div>

          <.settings_fields form={@setup_form} settings={@settings}>
            <:set_picker>
              <.input
                :if={length(@sets) > 1}
                field={@setup_form[:set]}
                type="select"
                label="Card set"
                options={@sets |> Enum.with_index() |> Enum.map(fn {{name, _}, i} -> {name, i} end)}
              />
            </:set_picker>
          </.settings_fields>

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
        me: viewer(assigns)
      )

    ~H"""
    <Layouts.app flash={@flash}>
      <.game_table
        game={@game}
        me={@me}
        bots={@bots}
        recaps={@recaps}
        selected={@selected}
        rotation={@rotation}
        targets={@targets}
      >
        <:panel :if={not @revealed? and @player not in @bots}>
          <div id="curtain" class="toy-panel p-6 text-center space-y-3">
            <p class="text-lg">Pass the screen to <strong>{@player}</strong>.</p>
            <button id="reveal" phx-click="reveal" class="btn btn-primary">
              Show {@player}'s hand
            </button>
          </div>
        </:panel>
        <:game_over_actions>
          <button id="new-game" phx-click="new_game" class="btn btn-primary">New game</button>
        </:game_over_actions>
      </.game_table>
    </Layouts.app>
    """
  end
end
