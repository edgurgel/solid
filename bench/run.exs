# Benchee suite for Solid, driven by the template fixtures in `bench/fixtures`.
#
#     mix run bench/run.exs
#
# Each fixture becomes one Benchee job, measured twice: once for `Solid.parse/2`
# and once for `Solid.render/3` on the already-parsed template.
#
# Environment variables:
#
#   ONLY=004,005    only run the listed fixtures (default: all fixtures)
#   WARMUP=1        warmup seconds per job (default: 1)
#   TIME=3          measurement seconds per job (default: 3)
#   MEMORY=1        memory measurement seconds per job, 0 to skip (default: 1)
#   ONLY=partials  run single and repeated render calls using the fixture partials
#   PARTIALS=memory  use disk (default), memory, prepared, bundle, or cached partials
#   BASELINE=path   compare against a second dev build (see README)
#   MEASURE=render  time render (default), parse or total in comparison mode
#   BASELINE_PARTIALS=disk   compare partial modes, using this build unless BASELINE is set

Code.require_file("support.exs", __DIR__)

root = Path.join(__DIR__, "fixtures")
mode = System.get_env("PARTIALS", "disk")
baseline = System.get_env("BASELINE")
baseline_mode = System.get_env("BASELINE_PARTIALS")

seconds = fn name, default ->
  name |> System.get_env(default) |> Float.parse() |> elem(0)
end

only =
  case System.get_env("ONLY") do
    nil -> nil
    csv -> String.split(csv, ",", trim: true)
  end

pages =
  root
  |> File.ls!()
  |> Enum.sort()
  |> Enum.filter(&File.dir?(Path.join(root, &1)))
  |> Enum.map(&{&1, &1, nil})

# Use the fixture partials with explicit arguments. Compare a render tag
# in a 50-row loop with one render-for tag over the very same list.
partials = [
  {"header", "001", "{% render 'header.liquid', site_name: site_name %}"},
  {"footer", "001",
   "{% render 'footer.liquid', site_name: site_name, site_description: site_description %}"},
  {"snippet", "006", "{% render 'snippet.liquid' %}"},
  {"post", "001", "{% render 'featured_content.liquid', featured_post: posts[0] %}"},
  {"loop_render", "001",
   "{% for post in posts %}{% render 'featured_content.liquid', featured_post: post %}{% endfor %}"},
  {"render_for", "001", "{% render 'featured_content.liquid' for posts as featured_post %}"}
]

selected =
  if only do
    Enum.filter(pages ++ partials, fn {name, _, source} ->
      name in only or ("partials" in only and not is_nil(source))
    end)
  else
    pages
  end

fixtures =
  for {name, id, source} <- selected do
    dir = Path.join(root, id)
    template_dir = Path.join(dir, "templates")
    source = source || File.read!(Path.join(template_dir, "index.liquid"))
    data = dir |> Path.join("data.json") |> File.read!() |> Jason.decode!()

    data =
      if name in ["loop_render", "render_for"] do
        Map.update!(data, "posts", &Enum.take(Stream.cycle(&1), 50))
      else
        data
      end

    {name, source, data, template_dir}
  end

# Keep the vendored fixtures unchanged. Report unsupported templates, and
# fail the run if a supported template does not render cleanly.
fixtures =
  Enum.filter(fixtures, fn {name, source, _, _} ->
    case Solid.parse(source) do
      {:ok, _} ->
        true

      {:error, error} ->
        reason = error |> Exception.message() |> String.split("\n", parts: 2) |> hd()
        IO.puts(:stderr, "skipping #{name}: #{reason}")
        false
    end
  end)

if fixtures == [], do: Mix.raise("no runnable fixtures in #{root}")

if baseline || baseline_mode do
  before = baseline_mode || mode
  current = Mix.Project.build_path()
  IO.puts("Partials: #{before} → #{mode}")

  metric =
    case System.get_env("MEASURE", "render") do
      "render" -> :render
      "parse" -> :parse
      "total" -> :total
      other -> Mix.raise("expected render, parse or total for MEASURE, got #{inspect(other)}")
    end

  Bench.Compare.run(fixtures, {baseline || current, before}, {current, mode}, metric)
else
  IO.puts("Partials: #{mode}")

  opts_for = fn suite ->
    [
      title: suite,
      warmup: seconds.("WARMUP", "1"),
      time: seconds.("TIME", "3"),
      memory_time: seconds.("MEMORY", "1"),
      print: [fast_warning: false]
    ]
  end

  directories = fixtures |> Enum.map(&elem(&1, 3)) |> Enum.uniq()
  options = Map.new(directories, &{&1, Bench.FileSystem.options(&1, mode)})

  fixtures =
    for {name, source, data, dir} <- fixtures do
      opts = Map.fetch!(options, dir)
      template = Solid.parse!(source, opts)
      # Solid.render!/3 can hide non-strict errors. Check the full result first.
      case Solid.render(template, data, opts) do
        {:ok, _, []} -> :ok
        result -> Mix.raise("failed to render #{name}: #{inspect(result)}")
      end

      {name, source, data, opts}
    end

  if mode in ["prepared", "bundle"] do
    setup_jobs =
      directories
      |> Map.new(fn dir ->
        sources = Bench.FileSystem.sources(dir)

        prepare =
          if mode == "bundle", do: &Solid.Bundle.build!/1, else: &Solid.FileSystem.prepare/1

        {Path.basename(Path.dirname(dir)), fn -> prepare.(sources) end}
      end)

    Benchee.run(setup_jobs, opts_for.("prepare partials"))
  end

  parse_jobs =
    Map.new(fixtures, fn {name, source, _data, opts} ->
      {name, fn -> Solid.parse!(source, opts) end}
    end)

  render_jobs =
    Map.new(fixtures, fn {name, source, data, opts} ->
      template = Solid.parse!(source, opts)
      {name, fn -> Solid.render!(template, data, opts) end}
    end)

  Benchee.run(parse_jobs, opts_for.("parse"))
  Benchee.run(render_jobs, opts_for.("render"))
end
