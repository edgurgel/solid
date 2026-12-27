defmodule Solid.Bundle.Store do
  @moduledoc false
  use GenServer

  # Readers never call the writer. New entries get their own persistent
  # term so publishing one bundle does not replace all the others.
  def get(key) do
    case :persistent_term.get({__MODULE__, key}, nil) do
      {_, bundle} -> bundle
      nil -> nil
    end
  end

  def put(key, bundle, limit, batch), do: call({:put, key, bundle, limit, batch})
  def put_new(key, bundle, limit, batch), do: call({:put_new, key, bundle, limit, batch})
  def retire(key), do: call({:retire, key})
  def evict(count), do: call({:evict, count})
  def count, do: call(:count)

  defp call(request) do
    pid =
      case Process.whereis(__MODULE__) do
        nil ->
          # The store outlives the process which first publishes a bundle.
          case GenServer.start(__MODULE__, [], name: __MODULE__) do
            {:ok, pid} -> pid
            {:error, {:already_started, pid}} -> pid
          end

        pid ->
          pid
      end

    GenServer.call(pid, request, :infinity)
  end

  @impl true
  def init([]) do
    # Reconstruct the bounded list after a writer restart. Only keys live
    # in the writer's state, never a second copy of the parsed templates.
    keys =
      for {{__MODULE__, key}, {age, _}} <- :persistent_term.get(), do: {age, key}

    {:ok, keys |> Enum.sort() |> Enum.map(&elem(&1, 1))}
  end

  @impl true
  def handle_call(:count, _from, keys), do: {:reply, length(keys), keys}

  def handle_call({:put_new, key, bundle, limit, batch}, _from, keys) do
    case get(key) do
      nil ->
        keys = publish(keys, key, bundle, limit, batch)
        {:reply, {:ok, get(key)}, keys}

      existing ->
        {:reply, {:ok, existing}, keys}
    end
  end

  def handle_call({:put, key, bundle, limit, batch}, _from, keys) do
    {:reply, :ok, publish(keys, key, bundle, limit, batch)}
  end

  def handle_call({:retire, key}, _from, keys) do
    :persistent_term.erase({__MODULE__, key})
    {:reply, :ok, List.delete(keys, key)}
  end

  def handle_call({:evict, count}, _from, keys) do
    {evicted, remaining} = remove_oldest(keys, count)
    {:reply, evicted, remaining}
  end

  defp publish(keys, key, bundle, limit, batch) do
    :persistent_term.put({__MODULE__, key}, {System.unique_integer([:monotonic]), bundle})
    keys = List.delete(keys, key)
    overflow = length(keys) + 1 - limit

    remaining =
      if overflow > 0 do
        {_, remaining} = remove_oldest(keys, max(overflow, batch))
        remaining
      else
        keys
      end

    remaining ++ [key]
  end

  defp remove_oldest(keys, count) do
    {evicted, remaining} = Enum.split(keys, count)
    Enum.each(evicted, &:persistent_term.erase({__MODULE__, &1}))
    {evicted, remaining}
  end
end
