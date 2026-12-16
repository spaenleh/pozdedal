defmodule PozdedalWeb.PlayLive do
  @moduledoc """
  Local hot-seat play: 2–4 players share one screen. The game is kept in
  `Pozdedal.HotSeat` under the id in the URL, so a reload resumes it. Between
  turns a curtain hides the hands until the next player reveals theirs.
  """

  use PozdedalWeb, :live_view

  import PozdedalWeb.GameComponents

  alias Pozdedal.{Catalog, HotSeat}
  alias Pozdedal.Engine.{CardSetFile, Game}

  @impl true
  def mount(params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Hot-seat game",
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
         |> push_navigate(to: ~p"/local")}
    end
  end

  def handle_params(_params, _uri, socket),
    do: {:noreply, assign(socket, game: nil, game_id: nil)}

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
             |> push_patch(to: ~p"/local/#{id}")}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Cannot start: #{inspect(reason)}")}
        end
    end
  end

  # -- turn -------------------------------------------------------------------

  def handle_event("reveal", _params, socket), do: {:noreply, assign(socket, revealed?: true)}

  def handle_event("new_game", _params, socket),
    do: {:noreply, socket |> clear_flash() |> push_patch(to: ~p"/local")}

  def handle_event(event, params, socket) do
    case handle_turn_event(event, params, socket) do
      {:ui, socket} -> {:noreply, clear_flash(socket)}
      {:move, move} -> {:noreply, play(socket, move)}
      {:error, message} -> {:noreply, put_flash(socket, :error, message)}
    end
  end

  defp play(socket, move) do
    game = socket.assigns.game
    player = Game.current_player(game)

    case Game.play(game, player, move) do
      {:ok, new_game} ->
        :ok = HotSeat.put(socket.assigns.game_id, new_game)
        socket = socket |> clear_flash() |> assign(game: new_game) |> init_turn()

        case move do
          {:lay, _, _, _} ->
            socket

          {:harvest, targets} ->
            socket
            |> put_flash(:info, "#{player} harvested #{length(targets)} card(s).")
            |> new_turn()

          _ ->
            new_turn(socket)
        end

      {:error, reason} ->
        put_flash(socket, :error, explain(reason))
    end
  end

  defp new_turn(socket), do: socket |> assign(revealed?: false) |> init_turn()

  defp set_index(params, socket) do
    case Integer.parse(params["set"] || "0") do
      {i, ""} when i in 0..(length(socket.assigns.sets) - 1)//1 -> i
      _ -> 0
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
            Everyone plays on this screen, taking turns.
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
    assigns = assign(assigns, :player, Game.current_player(assigns.game))

    ~H"""
    <Layouts.app flash={@flash}>
      <.game_table
        game={@game}
        me={if @revealed?, do: @player}
        selected={@selected}
        rotation={@rotation}
        targets={@targets}
      >
        <:panel :if={not @revealed?}>
          <div id="curtain" class="rounded-2xl bg-base-200 p-6 text-center space-y-3">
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
