defmodule Argus.Design.ConfigTest do
  use ExUnit.Case, async: true

  alias Argus.Design.Config

  @moduletag :tmp_dir

  test "the keys Mix's and Erlang's configuration set, under conditions too", %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "config"))

    File.write!(Path.join(dir, "config/config.exs"), """
    import Config

    config :app, timeout: 5, retries: 3
    config :app, App.Repo, pool_size: 10
    config :logger, :level, :info

    if config_env() == :prod do
      config :app, :api_url, "https://example.com"
    end

    import_config "\#{config_env()}.exs"
    """)

    File.write!(Path.join(dir, "config/broken.exs"), "config :app, (")

    File.write!(Path.join(dir, "config/sys.config"), """
    [{app, [
       {pool, 4}
     ]}].
    """)

    assert Enum.sort(Config.sets(dir)) == [
             {:app, App.Repo, "config/config.exs", 4},
             {:app, :api_url, "config/config.exs", 8},
             {:app, :pool, "config/sys.config", 2},
             {:app, :retries, "config/config.exs", 3},
             {:app, :timeout, "config/config.exs", 3},
             {:logger, :level, "config/config.exs", 5}
           ]
  end

  test "the keys an application's code reads at compile time, from its .app", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "app.app"), """
    {application,app,[{compile_env,[{app,['Elixir.App.Endpoint',debug],error},{app,[mode],{ok,fast}}]},{vsn,"1.0.0"}]}.
    """)

    assert Enum.sort(Config.compile_env([dir])) == [{:app, App.Endpoint}, {:app, :mode}]
  end
end
