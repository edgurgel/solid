defmodule Solid.FuzzTest do
  use ExUnit.Case, async: true
  use ExFuzz

  @templates [
    "{% assign greeting = \"Hello\" | upcase %}{{ greeting }}, {{ name | default: \"you\" }}!",
    "{% for item in items limit: 3 %}{{ forloop.index }}: {{ item | plus: 1 }}{% unless forloop.last %}, {% endunless %}{% endfor %}",
    "{% if count > 2 and flag %}many{% elsif count == 0 %}none{% else %}{{ count | times: 2 }}{% endif %}",
    "{% case name %}{% when \"x\" %}x{% else %}{{ name | split: \"\" | reverse | join }}{% endcase %}",
    "{% raw %}{{ not rendered }}{% endraw %}{% comment %}hidden{% endcomment %}",
    "{{ product.title }}: {{ product.price | times: 1.5 }}",
    "{% for user in users %}{{ user.name | default: \"anon\" }}{% endfor %}"
  ]

  @values [
    %{"name" => "fuzz"},
    %{"items" => [1, 2, 3]},
    %{"count" => 3, "flag" => true},
    %{"name" => "x"},
    %{},
    %{"product" => %{"title" => "fuzz", "price" => 2.5}},
    %{"users" => [%{"name" => nil}, %{"name" => "x"}]}
  ]

  fuzz "parse/1 never crashes", template <- string(), seeds: @templates do
    Solid.parse(template)
  end

  @scalar one_of([integer(), float(), string(), boolean(), constant(nil)])

  fuzz "render/2 never crashes",
       {template, values} <-
         tuple({
           string(),
           map_of(
             string(),
             one_of([
               @scalar,
               list_of(@scalar, max_length: 4),
               map_of(string(), @scalar, max_length: 4),
               list_of(map_of(string(), @scalar, max_length: 2), max_length: 2)
             ]),
             max_length: 4
           )
         }),
       seeds: Enum.zip(@templates, @values) do
    with {:ok, parsed} <- Solid.parse(template) do
      Solid.render(parsed, values)
    end
  end
end
