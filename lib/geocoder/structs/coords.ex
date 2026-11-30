defmodule Geocoder.Coords do
  @moduledoc """
  The result of a geocoding or reverse geocoding request.

    * `:lat`, `:lon` - the coordinates
    * `:bounds` - a `Geocoder.Bounds` struct, the bounding box of the result
    * `:location` - a `Geocoder.Location` struct, the address of the result
    * `:partial_match` - `true` when the provider reports that it only matched part of the
      query. Only some providers set it
  """

  @type t :: %__MODULE__{
          lat: float() | nil,
          lon: float() | nil,
          bounds: Geocoder.Bounds.t() | nil,
          location: Geocoder.Location.t() | nil,
          partial_match: boolean() | nil
        }

  defstruct lat: nil,
            lon: nil,
            bounds: %Geocoder.Bounds{},
            location: %Geocoder.Location{},
            partial_match: nil
end
