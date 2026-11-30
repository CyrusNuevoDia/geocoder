defmodule Geocoder.JSONCodec do
  @moduledoc """
  Defines the specification for a JSON codec.

  Geocoder supports the use of your favorite JSON codec provided it fulfills this specification.
  Jason fulfills this spec without modification, and is the default.

  The codecs are optional dependencies, so add the one you use to your `mix.exs` file:

  | Codec | Dependency | `:json_codec` |
  |---|---|---|
  | Jason (default) | `{:jason, "~> 1.2"}` | `Jason` |
  | JSX | `{:jsx, "~> 2.8 or ~> 3.0"}` | `Geocoder.JSONCodec.JSX` |

  and select it with the `:json_codec` option:

  ```elixir
  {Geocoder.Supervisor, worker_config: [json_codec: Geocoder.JSONCodec.JSX]}
  ```

  If your library does not match the specification, see the contents of `Geocoder.JSONCodec.JSX`
  for an example of how to wrap it.
  """

  @callback encode!(%{}) :: String.t()
  @callback encode(%{}) :: {:ok, String.t()} | {:error, String.t()}

  @callback decode!(String.t()) :: %{}
  @callback decode(String.t()) :: {:ok, %{}} | {:error, %{}}
end
