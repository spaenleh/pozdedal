defmodule Pozdedal.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      PozdedalWeb.Telemetry,
      Pozdedal.Repo,
      {DNSCluster, query: Application.get_env(:pozdedal, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Pozdedal.PubSub},
      Pozdedal.HotSeat,
      {Registry, keys: :unique, name: Pozdedal.Play.Registry},
      {DynamicSupervisor, name: Pozdedal.Play.Supervisor, strategy: :one_for_one},
      # Start to serve requests, typically the last entry
      PozdedalWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Pozdedal.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    PozdedalWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
