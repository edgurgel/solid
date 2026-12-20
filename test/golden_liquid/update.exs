# Downloads the Golden Liquid test suite at a pinned commit.
#
#     mix golden.update          # latest commit on main
#     mix golden.update <ref>    # a commit, tag or branch
#
# Writes golden_liquid.json, its LICENSE and the commit SHA (VERSION) next to
# this script. Then run `mix test --only golden` and triage what changed.

repo = "jg-rp/golden-liquid"
dir = Path.dirname(__ENV__.file)

ref =
  case System.argv() do
    [] -> "main"
    [ref] -> ref
    _ -> Mix.raise("Usage: mix golden.update [ref]")
  end

# Mix only loads the OTP applications the project declares
Enum.each([:inets, :ssl, :public_key], &Mix.ensure_application!/1)
{:ok, _} = Application.ensure_all_started([:inets, :ssl])

get = fn url, headers ->
  ssl = [
    verify: :verify_peer,
    cacerts: :public_key.cacerts_get(),
    customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
  ]

  headers = [{~c"user-agent", ~c"solid-golden-update"} | headers]

  case :httpc.request(:get, {String.to_charlist(url), headers}, [ssl: ssl], body_format: :binary) do
    {:ok, {{_, 200, _}, _, body}} -> body
    {:ok, {{_, status, _}, _, body}} -> Mix.raise("GET #{url} returned #{status}: #{body}")
    {:error, reason} -> Mix.raise("GET #{url} failed: #{inspect(reason)}")
  end
end

sha =
  get.("https://api.github.com/repos/#{repo}/commits/#{ref}", [
    {~c"accept", ~c"application/vnd.github.sha"}
  ])
  |> String.trim()

raw = "https://raw.githubusercontent.com/#{repo}/#{sha}"
suite = get.("#{raw}/golden_liquid.json", [])
count = suite |> Jason.decode!() |> Map.fetch!("tests") |> length()

version_file = Path.join(dir, "VERSION")
old_sha = if File.exists?(version_file), do: String.trim(File.read!(version_file)), else: "none"

File.write!(Path.join(dir, "golden_liquid.json"), suite)
File.write!(Path.join(dir, "LICENSE"), get.("#{raw}/LICENSE", []))
File.write!(version_file, sha <> "\n")

Mix.shell().info("""
Golden Liquid #{old_sha} -> #{sha} (#{count} cases)

Next: mix test --only golden
A new failure is either a Solid bug to fix or a case to list in
test/golden_liquid/skips.exs with a reason.\
""")
