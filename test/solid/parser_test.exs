defmodule Solid.ParserTest do
  use ExUnit.Case, async: true
  alias Solid.Parser
  alias Solid.Tags
  alias Solid.ParserContext

  defp parse(template, opts \\ []) do
    Parser.parse(template, opts)
  end

  describe "maybe_tokenize_tag/2" do
    test "normal mode tag is found" do
      template = "{% my_tag 123 %}"
      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.maybe_tokenize_tag("my_tag", context) == {
               :tag,
               "my_tag",
               [{:integer, %{line: 1, column: 11}, 123}, {:end, %{line: 1, column: 15}}],
               %Solid.ParserContext{rest: "", line: 1, column: 17, mode: :normal, tags: nil}
             }
    end

    test "normal mode tag is not found" do
      template = "{% not_my_tag 123 %}"
      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.maybe_tokenize_tag("my_tag", context) == {
               :not_found,
               %ParserContext{
                 rest: "{% not_my_tag 123 %}",
                 line: 1,
                 column: 1,
                 mode: :normal
               }
             }
    end

    test "liquid mode tag is found" do
      template = "    my_tag 123\n"
      context = %ParserContext{rest: template, line: 1, column: 1, mode: :liquid_tag}

      assert Parser.maybe_tokenize_tag("my_tag", context) == {
               :tag,
               "my_tag",
               [
                 {:integer, %{column: 12, line: 1}, 123},
                 {:end, %{column: 15, line: 1}}
               ],
               %Solid.ParserContext{
                 column: 1,
                 line: 2,
                 mode: :liquid_tag,
                 rest: ""
               }
             }
    end

    test "liquid mode tag is found and liquid tag ends" do
      template = "    my_tag 123 %}"
      context = %ParserContext{rest: template, line: 1, column: 1, mode: :liquid_tag}

      assert Parser.maybe_tokenize_tag("my_tag", context) == {
               :tag,
               "my_tag",
               [
                 {:integer, %{column: 12, line: 1}, 123},
                 {:end, %{column: 16, line: 1}}
               ],
               %Solid.ParserContext{
                 column: 16,
                 line: 1,
                 mode: :liquid_tag,
                 rest: "%}",
                 tags: nil
               }
             }
    end

    test "liquid mode tag is not found" do
      template = "not_my_tag 123\n"
      context = %ParserContext{rest: template, line: 1, column: 1, mode: :liquid_tag}

      assert Parser.maybe_tokenize_tag("my_tag", context) == {
               :not_found,
               %ParserContext{
                 line: 1,
                 column: 1,
                 mode: :liquid_tag,
                 rest: template
               }
             }
    end
  end

  describe "remove_blank_text_if_blank_body/3" do
    test "remove text entries if all entries are blank" do
      template = """
      {% assign x = y %}
       {% comment %}
      comment
      {% endcomment %}
      {% # another comment %}
      """

      assert {:ok,
              entries = [
                %Solid.Tags.AssignTag{},
                %Solid.Text{text: "\n "},
                %Solid.Tags.CommentTag{},
                %Solid.Text{text: "\n"},
                %Solid.Tags.InlineCommentTag{},
                %Solid.Text{text: "\n"}
              ]} = parse(template)

      assert [
               %Solid.Tags.AssignTag{},
               %Solid.Tags.CommentTag{},
               %Solid.Tags.InlineCommentTag{}
             ] = Parser.remove_blank_text_if_blank_body(entries)
    end

    test "do nothing if text is not blank" do
      template = """
      {% assign x = y %}
      1 {% comment %}
      comment
      {% endcomment %}
      2 {% # another comment %}
      3
      """

      assert {:ok,
              entries = [
                %Solid.Tags.AssignTag{},
                %Solid.Text{text: "\n1 "},
                %Solid.Tags.CommentTag{},
                %Solid.Text{text: "\n2 "},
                %Solid.Tags.InlineCommentTag{},
                %Solid.Text{text: "\n3\n"}
              ]} = parse(template)

      assert ^entries = Parser.remove_blank_text_if_blank_body(entries)
    end

    test "do nothing if at least one entry is not blank" do
      template = """
      {% assign x = y %}
      {% echo 'not blank' %}
       {% comment %}
      comment
      {% endcomment %}
      {% # another comment %}
      """

      assert {:ok,
              entries = [
                %Solid.Tags.AssignTag{},
                %Solid.Text{},
                %Solid.Tags.EchoTag{},
                %Solid.Text{},
                %Solid.Tags.CommentTag{},
                %Solid.Text{},
                %Solid.Tags.InlineCommentTag{},
                %Solid.Text{}
              ]} = parse(template)

      assert ^entries = Parser.remove_blank_text_if_blank_body(entries)
    end
  end

  describe "parse_liquid_entry/1" do
    test "parse a liquid entry" do
      template = "{% echo 'yo' %} {% dont parse me just yet - %} }}"
      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.parse_liquid_entry(context) ==
               {:ok,
                [
                  %Solid.Tags.EchoTag{
                    loc: %Parser.Loc{line: 1, column: 1},
                    object: %Solid.Object{
                      loc: %Parser.Loc{line: 1, column: 9},
                      argument: %Solid.Literal{
                        loc: %Parser.Loc{line: 1, column: 9},
                        value: "yo"
                      },
                      filters: []
                    }
                  }
                ],
                %Solid.ParserContext{
                  rest: " {% dont parse me just yet - %} }}",
                  line: 1,
                  column: 16,
                  mode: :normal
                }}
    end

    test "parse a complex liquid entry" do
      template = "{% if true %} true {% endif %} {% dont parse me just yet - %} }}"
      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert {
               :ok,
               [
                 %Solid.Tags.IfTag{
                   body: [
                     %Solid.Text{loc: %Solid.Parser.Loc{line: 1, column: 14}, text: " true "}
                   ],
                   condition: %Solid.UnaryCondition{},
                   else_body: [],
                   elsifs: [],
                   tag_name: :if
                 }
               ],
               %Solid.ParserContext{
                 column: 31,
                 line: 1,
                 mode: :normal,
                 rest: " {% dont parse me just yet - %} }}"
               }
             } = Parser.parse_liquid_entry(context)
    end

    test "text" do
      template = "text {{ obj }}"
      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.parse_liquid_entry(context) ==
               {:ok,
                [
                  %Solid.Text{
                    loc: %Parser.Loc{column: 1, line: 1},
                    text: "text "
                  }
                ],
                %Solid.ParserContext{
                  rest: "{{ obj }}",
                  line: 1,
                  column: 6,
                  mode: :normal
                }}
    end

    test "text with newlines and every whitespace character tracks line/column" do
      # The text run mixes space, tab (\t), carriage return (\r), vertical tab
      # (\v), form feed (\f) and two line feeds (\n). Only \n advances the line;
      # the resulting column is measured from the last \n. Every byte, including
      # all whitespace, is preserved verbatim in the Text content.
      text = "ab\tc\r\nde\v\ffg\nhi "
      template = text <> "{{ obj }}"
      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.parse_liquid_entry(context) ==
               {:ok,
                [
                  %Solid.Text{
                    loc: %Parser.Loc{line: 1, column: 1},
                    text: "ab\tc\r\nde\v\ffg\nhi "
                  }
                ],
                %Solid.ParserContext{
                  rest: "{{ obj }}",
                  # 2 line feeds in the text -> line 1 + 2
                  line: 3,
                  # "hi " (3 bytes) follow the last line feed -> column 4
                  column: 4,
                  mode: :normal
                }}
    end

    test "left-trimming delimiter strips a trailing run of every whitespace, across newlines" do
      # A `{{-`/`{%-` delimiter trims the trailing whitespace run out of the
      # emitted text (here space, \t, \r, \v, \f and a \n), but the parser still
      # advances line/column over those consumed bytes.
      text = "keep \t\r\v\f\n \t"
      template = text <> "{{- obj }}"
      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.parse_liquid_entry(context) ==
               {:ok,
                [
                  %Solid.Text{
                    loc: %Parser.Loc{line: 1, column: 1},
                    text: "keep"
                  }
                ],
                %Solid.ParserContext{
                  rest: "{{- obj }}",
                  # the trimmed whitespace contained one line feed -> line 2
                  line: 2,
                  # " \t" (2 bytes) follow the last line feed -> column 3
                  column: 3,
                  mode: :normal
                }}
    end

    test "object" do
      template = "{{ obj }} text"
      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.parse_liquid_entry(context) == {
               :ok,
               [
                 %Solid.Object{
                   loc: %Parser.Loc{column: 4, line: 1},
                   argument: %Solid.Variable{
                     loc: %Parser.Loc{line: 1, column: 4},
                     identifier: "obj",
                     accesses: [],
                     original_name: "obj"
                   },
                   filters: []
                 }
               ],
               %Solid.ParserContext{
                 column: 10,
                 line: 1,
                 mode: :normal,
                 rest: " text"
               }
             }
    end

    test "liquid tag changes mode" do
      template = """
      {% liquid
      echo 'ya'
      %}
      """

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.parse_liquid_entry(context) == {
               :ok,
               [],
               %Solid.ParserContext{
                 line: 1,
                 column: 10,
                 mode: :liquid_tag,
                 rest: "\necho 'ya'\n%}\n"
               }
             }
    end

    test "tag inside liquid_tag mode" do
      template = """
      echo 'ya'
      %}
      """

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :liquid_tag}

      assert Parser.parse_liquid_entry(context) == {
               :ok,
               [
                 %Solid.Tags.EchoTag{
                   loc: %Parser.Loc{line: 1, column: 1},
                   object: %Solid.Object{
                     loc: %Parser.Loc{line: 1, column: 6},
                     argument: %Solid.Literal{loc: %Parser.Loc{line: 1, column: 6}, value: "ya"},
                     filters: []
                   }
                 }
               ],
               %Solid.ParserContext{
                 column: 1,
                 line: 2,
                 mode: :liquid_tag,
                 rest: "%}\n"
               }
             }
    end

    test "end tag inside liquid_tag mode" do
      template = " %} rest"

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :liquid_tag}

      assert Parser.parse_liquid_entry(context) == {
               :ok,
               [],
               %Solid.ParserContext{
                 column: 4,
                 line: 1,
                 mode: :normal,
                 rest: " rest"
               }
             }
    end

    test "end text liquid tag mode" do
      template = ""

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :liquid_tag}

      assert Parser.parse_liquid_entry(context) == {
               :error,
               "Liquid tag not terminated",
               %{column: 1, line: 1},
               %Solid.ParserContext{rest: "", line: 1, column: 1, mode: :normal}
             }
    end

    test "end text normal mode" do
      template = ""

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.parse_liquid_entry(context) == :ok
    end
  end

  describe "parse_until/3" do
    test "tag is found" do
      template = "{{ obj }} {% endif %} rest"

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert {:ok, [%Solid.Object{}, %Solid.Text{}], "endif", [end: %{line: 1, column: 20}],
              %Solid.ParserContext{rest: " rest", line: 1, column: 22, mode: :normal}} =
               Parser.parse_until(context, "endif", "endif not found")
    end

    test "tag is not found" do
      template = "{{ obj }} {% echo 'yo' %} rest"

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.parse_until(context, "endif", "endif not found") ==
               {:error, "endif not found", %{column: 31, line: 1}}
    end

    test "first tag found returns" do
      template = "{{ obj }} {% else %} {% endif %} rest"

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert {:ok,
              [
                %Solid.Object{},
                %Solid.Text{}
              ], "else", [end: %{line: 1, column: 19}],
              %Solid.ParserContext{
                rest: " {% endif %} rest",
                line: 1,
                column: 21,
                mode: :normal
              }} = Parser.parse_until(context, ["endif", "else"], "else or endif not found")
    end

    test "works fine with liquid tag before returning" do
      template = """
      {{obj}}
      {% liquid
      echo 'inside liquid tag'
      %}
      {% endif %}
      """

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert {
               :ok,
               [
                 %Solid.Object{},
                 %Solid.Text{},
                 %Solid.Tags.EchoTag{},
                 %Solid.Text{}
               ],
               "endif",
               [end: %{column: 10, line: 5}],
               %Solid.ParserContext{
                 column: 12,
                 line: 5,
                 mode: :normal,
                 rest: "\n"
               }
             } = Parser.parse_until(context, "endif", "endif not found")
    end

    test "doesn't allow liquid tag to close tag from outside" do
      template = """
      {% if true %}
      {% liquid
        endif
      %}
      """

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.parse_until(context, "endif", "endif not found") ==
               {:error, "Expected 'endif'", %{line: 1, column: 1}}
    end

    test "doesn't allow tag to close liquid tag" do
      template = """
      {% liquid
        if true
      %}
      {% endif %}
      """

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.parse_until(context, "endif", "endif not found") ==
               {:error, "Expected 'endif'", %{line: 2, column: 3}}
    end

    test "error found" do
      template = "{{ obj }} {% unknown_tag %} {% endif %} rest"

      context = %ParserContext{rest: template, line: 1, column: 1, mode: :normal}

      assert Parser.parse_until(context, "endif", "endif not found") ==
               {:error, "Unexpected tag 'unknown_tag'", %{line: 1, column: 11}}
    end
  end

  describe "parse/1" do
    test "object errors" do
      template = "{{ v1 v2 }} {{ v1 123 }}"

      assert parse(template) ==
               {:error,
                [
                  {"Unexpected token", %{line: 1, column: 7}},
                  {"Unexpected token", %{line: 1, column: 19}}
                ]}
    end

    test "empty object" do
      template = "{{}}"

      assert parse(template) ==
               {:ok,
                [
                  %Solid.Object{
                    loc: %Parser.Loc{column: 3, line: 1},
                    argument: %Solid.Literal{
                      loc: %Parser.Loc{column: 3, line: 1},
                      value: nil
                    },
                    filters: []
                  }
                ]}
    end

    test "object literal string single quotes" do
      template = "{{ 'a string' }}"

      assert parse(template) == {
               :ok,
               [
                 %Solid.Object{
                   loc: %Parser.Loc{column: 4, line: 1},
                   argument: %Solid.Literal{
                     loc: %Parser.Loc{column: 4, line: 1},
                     value: "a string"
                   },
                   filters: []
                 }
               ]
             }
    end

    test "object literal string double quotes" do
      template = ~s<{{ "a string" -}}>

      assert parse(template) == {
               :ok,
               [
                 %Solid.Object{
                   loc: %Parser.Loc{column: 4, line: 1},
                   argument: %Solid.Literal{
                     loc: %Parser.Loc{column: 4, line: 1},
                     value: "a string"
                   },
                   filters: []
                 }
               ]
             }
    end

    test "object literal integer" do
      template = "{{ 123 }}"

      assert parse(template) == {
               :ok,
               [
                 %Solid.Object{
                   loc: %Parser.Loc{column: 4, line: 1},
                   argument: %Solid.Literal{
                     loc: %Parser.Loc{column: 4, line: 1},
                     value: 123
                   },
                   filters: []
                 }
               ]
             }
    end

    test "object literal float" do
      template = "{{ 123.45 }}"

      assert parse(template) == {
               :ok,
               [
                 %Solid.Object{
                   loc: %Parser.Loc{column: 4, line: 1},
                   argument: %Solid.Literal{
                     loc: %Parser.Loc{column: 4, line: 1},
                     value: 123.45
                   },
                   filters: []
                 }
               ]
             }
    end

    test "object literal null" do
      template = "{{ nil }}"

      assert parse(template) == {
               :ok,
               [
                 %Solid.Object{
                   loc: %Parser.Loc{column: 4, line: 1},
                   argument: %Solid.Literal{value: nil, loc: %Parser.Loc{column: 4, line: 1}},
                   filters: []
                 }
               ]
             }
    end

    test "object literal true" do
      template = "{{ true }}"

      assert parse(template) == {
               :ok,
               [
                 %Solid.Object{
                   loc: %Parser.Loc{column: 4, line: 1},
                   argument: %Solid.Literal{
                     loc: %Parser.Loc{column: 4, line: 1},
                     value: true
                   },
                   filters: []
                 }
               ]
             }
    end

    test "object literal false" do
      template = "{{ false }}"

      assert parse(template) == {
               :ok,
               [
                 %Solid.Object{
                   loc: %Parser.Loc{column: 4, line: 1},
                   argument: %Solid.Literal{
                     loc: %Parser.Loc{column: 4, line: 1},
                     value: false
                   },
                   filters: []
                 }
               ]
             }
    end

    test "object with complex access" do
      template = "{{ greetings['first'][second].third[4][fifth['nested']]}}"

      assert parse(template) ==
               {:ok,
                [
                  %Solid.Object{
                    loc: %Parser.Loc{column: 4, line: 1},
                    argument: %Solid.Variable{
                      original_name: "greetings['first'][second].third[4][fifth['nested']]",
                      loc: %Parser.Loc{column: 4, line: 1},
                      identifier: "greetings",
                      accesses: [
                        %Solid.AccessLiteral{
                          loc: %Parser.Loc{column: 14, line: 1},
                          access_type: :brackets,
                          value: "first"
                        },
                        %Solid.AccessVariable{
                          loc: %Parser.Loc{column: 23, line: 1},
                          variable: %Solid.Variable{
                            original_name: "second",
                            loc: %Parser.Loc{column: 23, line: 1},
                            identifier: "second",
                            accesses: []
                          }
                        },
                        %Solid.AccessLiteral{
                          loc: %Parser.Loc{column: 31, line: 1},
                          access_type: :dot,
                          value: "third"
                        },
                        %Solid.AccessLiteral{
                          loc: %Parser.Loc{column: 37, line: 1},
                          access_type: :brackets,
                          value: 4
                        },
                        %Solid.AccessVariable{
                          loc: %Parser.Loc{column: 40, line: 1},
                          variable: %Solid.Variable{
                            original_name: "fifth['nested']",
                            loc: %Parser.Loc{column: 40, line: 1},
                            identifier: "fifth",
                            accesses: [
                              %Solid.AccessLiteral{
                                loc: %Parser.Loc{column: 46, line: 1},
                                access_type: :brackets,
                                value: "nested"
                              }
                            ]
                          }
                        }
                      ]
                    },
                    filters: []
                  }
                ]}
    end

    test "object filters" do
      template = "{{ false | default: 1, 2 | upcase }}"

      assert parse(template) == {
               :ok,
               [
                 %Solid.Object{
                   argument: %Solid.Literal{
                     loc: %Parser.Loc{column: 4, line: 1},
                     value: false
                   },
                   filters: [
                     %Solid.Filter{
                       function: "default",
                       loc: %Parser.Loc{column: 12, line: 1},
                       named_arguments: %{},
                       positional_arguments: [
                         %Solid.Literal{
                           loc: %Parser.Loc{
                             column: 21,
                             line: 1
                           },
                           value: 1
                         },
                         %Solid.Literal{
                           loc: %Parser.Loc{column: 24, line: 1},
                           value: 2
                         }
                       ]
                     },
                     %Solid.Filter{
                       loc: %Parser.Loc{line: 1, column: 28},
                       function: "upcase",
                       positional_arguments: [],
                       named_arguments: %{}
                     }
                   ],
                   loc: %Parser.Loc{column: 4, line: 1}
                 }
               ]
             }
    end

    test "object filter named argument" do
      template = "{{ false | replace: text: '123', number: 4 }}"

      assert parse(template) == {
               :ok,
               [
                 %Solid.Object{
                   argument: %Solid.Literal{
                     loc: %Parser.Loc{column: 4, line: 1},
                     value: false
                   },
                   filters: [
                     %Solid.Filter{
                       function: "replace",
                       loc: %Parser.Loc{column: 12, line: 1},
                       named_arguments: %{
                         "text" => %Solid.Literal{
                           loc: %Parser.Loc{column: 27, line: 1},
                           value: "123"
                         },
                         "number" => %Solid.Literal{
                           loc: %Parser.Loc{column: 42, line: 1},
                           value: 4
                         }
                       },
                       positional_arguments: []
                     }
                   ],
                   loc: %Parser.Loc{column: 4, line: 1}
                 }
               ]
             }
    end

    test "echo tag" do
      template = ~s<{% echo "I am a tag" | upcase %}>

      assert parse(template) ==
               {:ok,
                [
                  %Tags.EchoTag{
                    loc: %Parser.Loc{line: 1, column: 1},
                    object: %Solid.Object{
                      loc: %Parser.Loc{column: 9, line: 1},
                      argument: %Solid.Literal{
                        loc: %Parser.Loc{column: 9, line: 1},
                        value: "I am a tag"
                      },
                      filters: [
                        %Solid.Filter{
                          loc: %Parser.Loc{line: 1, column: 24},
                          function: "upcase",
                          positional_arguments: [],
                          named_arguments: %{}
                        }
                      ]
                    }
                  }
                ]}
    end

    test "liquid echo tag" do
      template = """
      {% liquid
      echo "hey"
      echo "I am a tag" | upcase %}
      """

      assert parse(template) ==
               {
                 :ok,
                 [
                   %Tags.EchoTag{
                     loc: %Parser.Loc{column: 10, line: 1},
                     object: %Solid.Object{
                       argument: %Solid.Literal{
                         loc: %Parser.Loc{column: 6, line: 2},
                         value: "hey"
                       },
                       filters: [],
                       loc: %Parser.Loc{column: 6, line: 2}
                     }
                   },
                   %Tags.EchoTag{
                     loc: %Parser.Loc{column: 1, line: 3},
                     object: %Solid.Object{
                       loc: %Parser.Loc{column: 6, line: 3},
                       argument: %Solid.Literal{
                         loc: %Parser.Loc{column: 6, line: 3},
                         value: "I am a tag"
                       },
                       filters: [
                         %Solid.Filter{
                           loc: %Parser.Loc{line: 3, column: 21},
                           function: "upcase",
                           positional_arguments: [],
                           named_arguments: %{}
                         }
                       ]
                     }
                   },
                   %Solid.Text{loc: %Parser.Loc{column: 30, line: 3}, text: "\n"}
                 ]
               }
    end

    test "assign tag" do
      template = ~s<{% assign myvariable1 = myvariable2 | plus: 999 %}>

      assert parse(template) ==
               {:ok,
                [
                  %Tags.AssignTag{
                    loc: %Parser.Loc{line: 1, column: 1},
                    argument: %Solid.Variable{
                      original_name: "myvariable1",
                      loc: %Parser.Loc{
                        column: 11,
                        line: 1
                      },
                      identifier: "myvariable1",
                      accesses: []
                    },
                    object: %Solid.Object{
                      loc: %Parser.Loc{column: 25, line: 1},
                      argument: %Solid.Variable{
                        original_name: "myvariable2",
                        loc: %Parser.Loc{column: 25, line: 1},
                        identifier: "myvariable2",
                        accesses: []
                      },
                      filters: [
                        %Solid.Filter{
                          loc: %Parser.Loc{line: 1, column: 39},
                          function: "plus",
                          positional_arguments: [
                            %Solid.Literal{
                              loc: %Parser.Loc{column: 45, line: 1},
                              value: 999
                            }
                          ],
                          named_arguments: %{}
                        }
                      ]
                    }
                  }
                ]}
    end

    test "capture tag" do
      template = ~s<{% capture var1 %} {{ yo }} {% endcapture %}>

      assert parse(template) == {
               :ok,
               [
                 %Tags.CaptureTag{
                   body: [
                     %Solid.Text{
                       loc: %Parser.Loc{column: 19, line: 1},
                       text: " "
                     },
                     %Solid.Object{
                       argument: %Solid.Variable{
                         original_name: "yo",
                         accesses: [],
                         identifier: "yo",
                         loc: %Parser.Loc{
                           column: 23,
                           line: 1
                         }
                       },
                       filters: [],
                       loc: %Parser.Loc{column: 23, line: 1}
                     },
                     %Solid.Text{loc: %Parser.Loc{column: 28, line: 1}, text: " "}
                   ],
                   loc: %Parser.Loc{column: 1, line: 1},
                   argument: %Solid.Variable{
                     original_name: "var1",
                     accesses: [],
                     identifier: "var1",
                     loc: %Parser.Loc{column: 12, line: 1}
                   }
                 }
               ]
             }
    end

    test "raw tag" do
      template = """
      {% raw -%}
      In Handlebars, {{ this }} will be HTML-escaped, but {{{ that }}} will not.
      {%- endraw -%}
      """

      assert parse(template) == {
               :ok,
               [
                 %Tags.RawTag{
                   loc: %Parser.Loc{line: 1, column: 1},
                   text:
                     "In Handlebars, {{ this }} will be HTML-escaped, but {{{ that }}} will not."
                 }
               ]
             }
    end

    test "liquid raw tag" do
      template = """
      {% liquid
      raw
      In Handlebars, {{ this }} will be HTML-escaped, but {{{ that }}} will not.
        %}
      endraw -%}
      """

      assert parse(template) == {
               :ok,
               [
                 %Solid.Tags.RawTag{
                   loc: %Solid.Parser.Loc{column: 10, line: 1},
                   text:
                     "In Handlebars, {{ this }} will be HTML-escaped, but {{{ that }}} will not.\n  %}"
                 }
               ]
             }
    end

    test "if tag" do
      template = ~s<# {% if true == false and 1 %} letter b {{ var }} {% endif %}>

      assert {:ok,
              [
                %Solid.Text{text: "# "},
                %Tags.IfTag{
                  tag_name: :if,
                  elsifs: [],
                  body: [
                    %Solid.Text{
                      text: " letter b "
                    },
                    %Solid.Object{
                      argument: %Solid.Variable{identifier: "var"}
                    },
                    %Solid.Text{text: " "}
                  ],
                  else_body: [],
                  condition: %Solid.BinaryCondition{
                    child_condition:
                      {:and,
                       %Solid.UnaryCondition{
                         child_condition: nil,
                         argument: %Solid.Literal{
                           value: 1
                         }
                       }},
                    left_argument: %Solid.Literal{
                      value: true
                    },
                    operator: :==,
                    right_argument: %Solid.Literal{
                      value: false
                    }
                  }
                }
              ]} = parse(template)
    end

    test "if with liquid tag inside" do
      template = """
      {% if true %}
        {% liquid
          echo 'yo'
        %}
      {% endif %}
      """

      assert {:ok,
              [
                %Solid.Tags.IfTag{
                  body: [
                    %Solid.Text{},
                    %Solid.Tags.EchoTag{},
                    %Solid.Text{}
                  ]
                },
                %Solid.Text{loc: %Solid.Parser.Loc{line: 5, column: 12}, text: "\n"}
              ]} = parse(template)
    end

    test "if with liquid tag complementing tag from outside" do
      template = """
      {% if true %}
        {% liquid
        echo 'true'
        else
        echo 'false'
        %}
      {% endif %}
      """

      assert parse(template) == {
               :error,
               [
                 {"Unexpected tag 'else'", %{line: 4, column: 1}}
               ]
             }
    end

    test "nested if tag" do
      template =
        ~s<{% if true %} first {% if true %} second {% endif %} third {% endif %} fourth>

      assert {:ok,
              [
                %Tags.IfTag{
                  tag_name: :if,
                  body: [
                    %Solid.Text{text: " first "},
                    %Tags.IfTag{
                      tag_name: :if,
                      body: [%Solid.Text{text: " second "}]
                    },
                    %Solid.Text{text: " third "}
                  ]
                },
                %Solid.Text{text: " fourth"}
              ]} = parse(template)
    end

    test "if else tag" do
      template = ~s<{% if true == false and 1 %} 1 {% else %} 2 {% endif %}>

      assert parse(template) ==
               {:ok,
                [
                  %Tags.IfTag{
                    tag_name: :if,
                    elsifs: [],
                    loc: %Parser.Loc{column: 1, line: 1},
                    body: [
                      %Solid.Text{loc: %Parser.Loc{column: 29, line: 1}, text: " 1 "}
                    ],
                    else_body: [
                      %Solid.Text{loc: %Parser.Loc{column: 42, line: 1}, text: " 2 "}
                    ],
                    condition: %Solid.BinaryCondition{
                      loc: %Parser.Loc{column: 7, line: 1},
                      child_condition:
                        {:and,
                         %Solid.UnaryCondition{
                           loc: %Parser.Loc{column: 25, line: 1},
                           child_condition: nil,
                           argument: %Solid.Literal{
                             loc: %Parser.Loc{column: 25, line: 1},
                             value: 1
                           }
                         }},
                      left_argument: %Solid.Literal{
                        loc: %Parser.Loc{column: 7, line: 1},
                        value: true
                      },
                      operator: :==,
                      right_argument: %Solid.Literal{
                        loc: %Parser.Loc{column: 15, line: 1},
                        value: false
                      }
                    }
                  }
                ]}
    end

    test "nested if tag under liquid tag" do
      template = """
      {% liquid
      if true
      echo 'first'
      if true
      echo 'sendo'
      endif
      echo 'third'
      endif
      echo 'fourth'
      %}
      """

      assert {
               :ok,
               [
                 %Tags.IfTag{
                   tag_name: :if,
                   elsifs: [],
                   body: [
                     %Tags.EchoTag{
                       loc: %{column: 1, line: 3},
                       object: %Solid.Object{
                         argument: %Solid.Literal{
                           loc: %Parser.Loc{
                             column: 6,
                             line: 3
                           },
                           value: "first"
                         },
                         filters: [],
                         loc: %Parser.Loc{column: 6, line: 3}
                       }
                     },
                     %Tags.IfTag{
                       tag_name: :if,
                       elsifs: [],
                       body: [
                         %Tags.EchoTag{
                           loc: %{column: 1, line: 5},
                           object: %Solid.Object{
                             argument: %Solid.Literal{
                               loc: %Parser.Loc{
                                 column: 6,
                                 line: 5
                               },
                               value: "sendo"
                             },
                             filters: [],
                             loc: %Parser.Loc{
                               column: 6,
                               line: 5
                             }
                           }
                         }
                       ],
                       condition: %Solid.UnaryCondition{
                         argument: %Solid.Literal{
                           loc: %Parser.Loc{
                             column: 4,
                             line: 4
                           },
                           value: true
                         },
                         child_condition: nil,
                         loc: %Parser.Loc{column: 4, line: 4}
                       },
                       else_body: [],
                       loc: %Parser.Loc{column: 1, line: 4}
                     },
                     %Tags.EchoTag{
                       loc: %{column: 1, line: 7},
                       object: %Solid.Object{
                         argument: %Solid.Literal{
                           loc: %Parser.Loc{
                             column: 6,
                             line: 7
                           },
                           value: "third"
                         },
                         filters: [],
                         loc: %Parser.Loc{column: 6, line: 7}
                       }
                     }
                   ],
                   condition: %Solid.UnaryCondition{
                     argument: %Solid.Literal{
                       loc: %Parser.Loc{column: 4, line: 2},
                       value: true
                     },
                     child_condition: nil,
                     loc: %Parser.Loc{column: 4, line: 2}
                   },
                   else_body: [],
                   loc: %Parser.Loc{column: 10, line: 1}
                 },
                 %Tags.EchoTag{
                   loc: %{column: 1, line: 9},
                   object: %Solid.Object{
                     argument: %Solid.Literal{
                       loc: %Parser.Loc{column: 6, line: 9},
                       value: "fourth"
                     },
                     filters: [],
                     loc: %Parser.Loc{column: 6, line: 9}
                   }
                 },
                 %Solid.Text{
                   loc: %Parser.Loc{column: 3, line: 10},
                   text: "\n"
                 }
               ]
             } = parse(template)
    end

    test "for tag" do
      template = """
      {% for i in array %} {{i}} {%- endfor -%}
      """

      assert parse(template) == {
               :ok,
               [
                 %Tags.ForTag{
                   loc: %Parser.Loc{column: 1, line: 1},
                   body: [
                     %Solid.Text{loc: %Parser.Loc{column: 21, line: 1}, text: " "},
                     %Solid.Object{
                       loc: %Parser.Loc{column: 24, line: 1},
                       argument: %Solid.Variable{
                         original_name: "i",
                         loc: %Parser.Loc{column: 24, line: 1},
                         identifier: "i",
                         accesses: []
                       },
                       filters: []
                     }
                   ],
                   else_body: [],
                   enumerable: %Solid.Variable{
                     original_name: "array",
                     loc: %Parser.Loc{column: 13, line: 1},
                     identifier: "array",
                     accesses: []
                   },
                   parameters: %{},
                   reversed: false,
                   variable: %Solid.Variable{
                     original_name: "i",
                     loc: %Parser.Loc{column: 8, line: 1},
                     identifier: "i",
                     accesses: []
                   }
                 }
               ]
             }
    end

    test "case tag" do
      template = """
      {% case product %}
      ignored
      {% when 'shoes' %}
        Shoes
      {% when 'shirts' %}
        Shirts
      {% endcase %}
      """

      assert parse(template) == {
               :ok,
               [
                 %Solid.Tags.CaseTag{
                   cases: [
                     {[
                        %Solid.Literal{
                          loc: %Parser.Loc{column: 9, line: 3},
                          value: "shoes"
                        }
                      ],
                      [
                        %Solid.Text{
                          loc: %Parser.Loc{column: 19, line: 3},
                          text: "\n  Shoes\n"
                        }
                      ]},
                     {[
                        %Solid.Literal{
                          loc: %Parser.Loc{column: 9, line: 5},
                          value: "shirts"
                        }
                      ],
                      [
                        %Solid.Text{
                          loc: %Parser.Loc{column: 20, line: 5},
                          text: "\n  Shirts\n"
                        }
                      ]}
                   ],
                   loc: %Parser.Loc{column: 1, line: 1},
                   argument: %Solid.Variable{
                     original_name: "product",
                     accesses: [],
                     identifier: "product",
                     loc: %Parser.Loc{column: 9, line: 1}
                   }
                 },
                 %Solid.Text{
                   loc: %Parser.Loc{column: 14, line: 7},
                   text: "\n"
                 }
               ]
             }
    end

    test "cycle tag" do
      template = ~s<{% cycle var1, "b", 1 %}>

      assert parse(template) == {
               :ok,
               [
                 %Tags.CycleTag{
                   loc: %Parser.Loc{column: 1, line: 1},
                   name: nil,
                   values: [
                     %Solid.Variable{
                       original_name: "var1",
                       loc: %Parser.Loc{column: 10, line: 1},
                       identifier: "var1",
                       accesses: []
                     },
                     %Solid.Literal{loc: %Parser.Loc{column: 16, line: 1}, value: "b"},
                     %Solid.Literal{loc: %Parser.Loc{column: 21, line: 1}, value: 1}
                   ]
                 }
               ]
             }
    end

    test "increment tag" do
      template = ~s<{% increment var1 %}>

      assert parse(template) == {
               :ok,
               [
                 %Solid.Tags.CounterTag{
                   loc: %Solid.Parser.Loc{column: 1, line: 1},
                   argument: %Solid.Variable{
                     original_name: "var1",
                     loc: %Solid.Parser.Loc{column: 14, line: 1},
                     identifier: "var1",
                     accesses: []
                   },
                   operation: :increment
                 }
               ]
             }
    end

    test "decrement tag" do
      template = ~s<{% decrement var1 %}>

      assert parse(template) == {
               :ok,
               [
                 %Solid.Tags.CounterTag{
                   loc: %Solid.Parser.Loc{column: 1, line: 1},
                   argument: %Solid.Variable{
                     original_name: "var1",
                     loc: %Solid.Parser.Loc{column: 14, line: 1},
                     identifier: "var1",
                     accesses: []
                   },
                   operation: :decrement
                 }
               ]
             }
    end

    test "continue tag" do
      template = ~s<{% continue %}>

      assert parse(template) ==
               {:ok, [%Tags.ContinueTag{loc: %Parser.Loc{column: 1, line: 1}}]}
    end

    test "break tag" do
      template = ~s<{% break %}>

      assert parse(template) == {:ok, [%Tags.BreakTag{loc: %Parser.Loc{column: 1, line: 1}}]}
    end

    test "comment tag" do
      template = """
      1
      {% comment %}
      Commented
      {% endcomment %}
      2
      {{ var }}
      """

      assert parse(template) ==
               {
                 :ok,
                 [
                   %Solid.Text{loc: %Parser.Loc{column: 1, line: 1}, text: "1\n"},
                   %Solid.Tags.CommentTag{loc: %Parser.Loc{column: 1, line: 2}},
                   %Solid.Text{loc: %Parser.Loc{column: 17, line: 4}, text: "\n2\n"},
                   %Solid.Object{
                     loc: %Solid.Parser.Loc{column: 4, line: 6},
                     argument: %Solid.Variable{
                       original_name: "var",
                       loc: %Solid.Parser.Loc{column: 4, line: 6},
                       identifier: "var",
                       accesses: []
                     },
                     filters: []
                   },
                   %Solid.Text{loc: %Parser.Loc{column: 10, line: 6}, text: "\n"}
                 ]
               }
    end

    test "liquid comment tag" do
      template = """
      {% liquid
      comment this is a comment
      endcomment
      %}
      """

      assert parse(template) == {
               :ok,
               [
                 %Solid.Tags.CommentTag{loc: %Parser.Loc{column: 10, line: 1}},
                 %Solid.Text{loc: %Parser.Loc{column: 3, line: 4}, text: "\n"}
               ]
             }
    end

    test "inline comment tag" do
      template = """

      {%-
        # Lorem ipsum dolor sit amet, consectetur adipiscing elit.
        # Something else
        -%}
      """

      assert parse(template) ==
               {:ok, [%Tags.InlineCommentTag{loc: %Parser.Loc{column: 1, line: 2}}]}
    end

    test "inline comment tag inside liquid tag" do
      template = """
      {%- liquid
      # Lorem ipsum
      # dolor

      # more text
      # explanation
      echo 'Hi '

      # Just a comment
      echo 'there!'
      -%}
      """

      assert parse(template) == {
               :ok,
               [
                 %Tags.InlineCommentTag{loc: %Parser.Loc{column: 11, line: 1}},
                 %Tags.InlineCommentTag{loc: %Parser.Loc{column: 1, line: 3}},
                 %Tags.InlineCommentTag{loc: %Parser.Loc{column: 1, line: 4}},
                 %Tags.InlineCommentTag{loc: %Parser.Loc{column: 1, line: 6}},
                 %Tags.EchoTag{
                   loc: %Parser.Loc{column: 1, line: 7},
                   object: %Solid.Object{
                     argument: %Solid.Literal{
                       loc: %Parser.Loc{column: 6, line: 7},
                       value: "Hi "
                     },
                     filters: [],
                     loc: %Parser.Loc{column: 6, line: 7}
                   }
                 },
                 %Tags.InlineCommentTag{loc: %Parser.Loc{column: 1, line: 8}},
                 %Tags.EchoTag{
                   loc: %Parser.Loc{column: 1, line: 10},
                   object: %Solid.Object{
                     argument: %Solid.Literal{
                       loc: %Parser.Loc{column: 6, line: 10},
                       value: "there!"
                     },
                     filters: [],
                     loc: %Parser.Loc{column: 6, line: 10}
                   }
                 }
               ]
             }
    end

    test "custom tag get_current_year" do
      template = "{% get_current_year %}"

      assert parse(template) ==
               {:error, [{"Unexpected tag 'get_current_year'", %{line: 1, column: 1}}]}

      tags =
        Solid.Tag.default_tags()
        |> Map.put("get_current_year", CustomTags.CurrentYear)

      assert parse(template, tags: tags) ==
               {:ok, [%CustomTags.CurrentYear{loc: %Parser.Loc{column: 1, line: 1}}]}
    end

    test "liquid tag can't close a tag" do
      template = "{% if true %}1{% liquid endif %}"

      assert parse(template) == {
               :error,
               [
                 {"Expected 'endif'", %{column: 1, line: 1}},
                 {"Unexpected tag 'endif'", %{column: 24, line: 1}}
               ]
             }
    end
  end

  describe "parse/1 errors" do
    test "empty brackets" do
      template = "{{ [] }}"

      assert parse(template) == {:error, [{"Argument expected", %{line: 1, column: 4}}]}
    end

    test "incomplete filter arguments" do
      template = "{{ object | default: }}"

      assert parse(template) == {:error, [{"Arguments expected", %{line: 1, column: 20}}]}
    end

    test "incomplete filter" do
      template = "{{ object | upcase | }}"

      assert parse(template) == {:error, [{"Filter expected", %{column: 20, line: 1}}]}
    end

    test "unknown tags" do
      template = """
      {% endunless %}

      {% endunless %}
      """

      assert parse(template) ==
               {:error,
                [
                  {"Unexpected tag 'endunless'", %{column: 1, line: 1}},
                  {"Unexpected tag 'endunless'", %{line: 3, column: 1}}
                ]}
    end

    test "broken tag" do
      template = "{% if - %}"

      assert parse(template) ==
               {:error,
                [
                  {"Expected 'endif'", %{column: 1, line: 1}},
                  {"Unexpected character '-'", %{column: 7, line: 1}}
                ]}
    end

    test "incomplete object" do
      template = "{{ abc"

      assert parse(template) ==
               {:error,
                [
                  {
                    "Tag or Object not properly terminated",
                    %{column: 1, line: 1}
                  }
                ]}
    end

    test "incomplete tag" do
      template = "{% if a == 3"

      assert parse(template) ==
               {:error,
                [
                  {
                    "Tag or Object not properly terminated",
                    %{column: 1, line: 1}
                  }
                ]}
    end

    test "incomplete liquid tag" do
      template = """
      {% liquid
      if true
      """

      assert {:error, _} = parse(template)
    end

    test "nested liquid tag can't open a block" do
      template = """
      {% liquid
        liquid if true
        echo 'a'
        endif
      %}
      """

      assert parse(template) ==
               {:error,
                [
                  {"Tags inside a nested liquid tag must end on the same line",
                   %{line: 2, column: 3}}
                ]}
    end

    test "nested liquid tag can't close a block" do
      template = """
      {% liquid
        if true
        liquid endif
      %}
      """

      assert {:error, errors} = parse(template)
      assert {"Unexpected tag 'endif'", %{line: 3, column: 10}} in errors
    end

    test "block opened in a liquid tag can't be closed by another liquid tag" do
      assert parse("{% liquid if true %}{% liquid endif %}") ==
               {:error,
                [
                  {"Expected 'endif'", %{line: 1, column: 11}},
                  {"Unexpected tag 'endif'", %{line: 1, column: 30}}
                ]}
    end

    test "block opened in a liquid tag can't span text and close in another liquid tag" do
      template = """
      {% liquid if true %}
      x
      {% liquid endif %}
      """

      assert parse(template) ==
               {:error,
                [
                  {"Expected 'endif'", %{line: 1, column: 11}},
                  {"Unexpected tag 'endif'", %{line: 3, column: 10}}
                ]}
    end

    test "unterminated nested liquid tag" do
      assert parse("{% liquid liquid") ==
               {:error, [{"Liquid tag not terminated", %{line: 1, column: 17}}]}
    end

    test "unterminated liquid tag" do
      assert parse("{% liquid") ==
               {:error, [{"Liquid tag not terminated", %{line: 1, column: 10}}]}

      assert parse("{% liquid\necho 1\n") ==
               {:error, [{"Liquid tag not terminated", %{line: 3, column: 1}}]}
    end

    test "incomplete tag inside liquid tag" do
      assert parse("{%liquid for") ==
               {:error, [{"Tag or Object not properly terminated", %{line: 1, column: 13}}]}

      assert parse("{% liquid if true") ==
               {:error, [{"Tag or Object not properly terminated", %{line: 1, column: 18}}]}
    end

    test "incomplete inline comment" do
      for template <- ["{%#", "{%# a comment", "{%# a comment\n", "{%# a comment\n# another"] do
        assert parse(template) ==
                 {:error, [{"Tag or Object not properly terminated", %{line: 1, column: 1}}]}
      end
    end

    test "inline comment in an unterminated liquid tag" do
      assert parse("{% liquid #") ==
               {:error, [{"Liquid tag not terminated", %{line: 1, column: 12}}]}

      assert parse("{% liquid # a comment") ==
               {:error, [{"Liquid tag not terminated", %{line: 1, column: 22}}]}
    end
  end

  describe "parse/1 errors inside blocks" do
    defp errors(template, opts \\ []) do
      {:error, errors} = Parser.parse(template, opts)
      Enum.map(errors, fn {reason, loc} -> {loc.line, loc.column, reason} end)
    end

    test "an error in a body does not affect the end tag" do
      assert errors("{% if y %}{{ a | }}{% endif %}{{ b | }}") ==
               [{1, 16, "Filter expected"}, {1, 36, "Filter expected"}]

      assert errors("{% for i in z %}{% if %}{% endfor %}{{ b | }}") ==
               [
                 {1, 17, "Expected 'endif'"},
                 {1, 23, "Argument expected"},
                 {1, 42, "Filter expected"}
               ]
    end

    test "every error in a body is reported once" do
      template = """
      {% case x %}
      {% when 1 %}{{ a | }}
      {% else %}{% capture y %}{{ b | }}{% endcapture %}
      {% endcase %}
      """

      assert errors(template) == [{2, 18, "Filter expected"}, {3, 31, "Filter expected"}]
    end

    test "each unclosed block is reported at its opening tag" do
      template = """
      {% unless x %}
      {% if y %}
      {{ a | }}{% for i in z %}
      """

      assert errors(template) == [
               {1, 1, "Expected 'endunless'"},
               {2, 1, "Expected 'endif'"},
               {3, 6, "Filter expected"},
               {3, 10, "Expected endfor"}
             ]
    end

    test "every kind of block is reported at its opening tag" do
      for {open, reason} <- [
            {"{% if a %}x{% elsif b %}", "Expected 'endif'"},
            {"{% if a %}x{% else %}", "Expected 'endif'"},
            {"{% if a %}x{% else %}y{% else %}", "Expected 'endif'"},
            {"{% unless a %}", "Expected 'endunless'"},
            {"{% for a in b %}x{% else %}", "Expected endfor"},
            {"{% case a %}{% when 1 %}", "Expected endcase"},
            {"{% capture a %}", "Expected endcapture"},
            {"{% ifchanged %}", "Expected 'endifchanged'"},
            {"{% tablerow a in b %}", "Expected endtablerow"},
            {"{% comment %}", "Comment tag not terminated"},
            {"{% raw %}", "Raw tag not terminated"},
            {"{% doc %}", "Doc tag not terminated"}
          ] do
        assert errors("a\n  #{open}\n text") == [{2, 3, reason}]
      end
    end

    test "the body of an unclosed comment, raw or doc is not parsed" do
      for tag <- ~w(comment raw doc) do
        assert [{1, 1, _}] = errors("{% #{tag} %}{{ a | }}")
      end
    end

    test "the innermost unclosed comment or raw is reported" do
      assert errors("{% comment %}\n{% raw %}{% endcomment %}") ==
               [{2, 1, "Raw tag not terminated"}]

      assert errors("{% comment %}\n{% comment %}{% endcomment %}") ==
               [{1, 1, "Comment tag not terminated"}]
    end

    test "a malformed opening tag does not affect the end tag" do
      for {template, errors} <- [
            {"{% if %}x{% endif %}", [{1, 7, "Argument expected"}]},
            {"{% unless %}x{% else %}y{% endunless %}", [{1, 11, "Argument expected"}]},
            {"{% for i of z %}{{ i | }}{% endfor %}",
             [{1, 10, "Expected 'in'"}, {1, 22, "Filter expected"}]},
            {"{% tablerow i %}{% endtablerow %}", [{1, 15, "Expected 'in'"}]},
            {"{% case %}{% when 1 %}{% endcase %}", [{1, 9, "Argument expected"}]},
            {"{% capture %}x{% endcapture %}", [{1, 12, "Argument expected"}]},
            {"{% ifchanged 1 %}x{% endifchanged %}", [{1, 14, "Unexpected token"}]},
            {"{% raw 1 %}{{ a | }}{% endraw %}", [{1, 8, "Unexpected token"}]},
            {"{% doc 1 %}{{ a | }}{% enddoc %}", [{1, 8, "Unexpected token"}]},
            {"{% doc %}{{ a | }}{% enddoc 1 %}", [{1, 29, "Unexpected token"}]},
            {"{% liquid\n  if\n  echo 1\n  endif\n%}", [{2, 5, "Argument expected"}]}
          ] do
        assert {template, errors(template)} == {template, errors}
      end
    end

    test "a malformed tag between branches does not affect the end tag" do
      for {template, errors} <- [
            {"{% if a %}x{% elsif %}y{% endif %}", [{1, 21, "Argument expected"}]},
            {"{% case a %}{% when %}{% when 1 2 %}{% endcase %}",
             [{1, 21, "Argument expected"}, {1, 33, "Expected ',' or 'or'"}]},
            {"{% case a %}{% else 1 %}{% endcase 2 %}",
             [{1, 21, "Unexpected token on else"}, {1, 36, "Unexpected token on endcase"}]}
          ] do
        assert {template, errors(template)} == {template, errors}
      end
    end

    test "an opening tag with an unexpected character ends at the first end or tag" do
      for template <- [
            "{% if a ? b %}x{% endif %}",
            "{% if a ? b }}x{% endif %}",
            "{% if a ? b x{% endif %}",
            "{% if a ? \"%}\" %}x{% endif %}",
            "{% liquid if a ? b\n echo 1\n endif %}",
            "{% liquid if a\n for a ? b\n endfor\n endif %}"
          ] do
        assert [{_, _, "Unexpected character '?'"}] = errors(template)
      end

      for tag <- ~w(raw comment doc), close <- ["%}", "}}", ""] do
        assert [{1, _, "Unexpected character '?'"}] =
                 errors("{% #{tag} ? #{close}{% end#{tag} %}")
      end

      assert [{1, 1, "Doc tag not terminated"}, {1, 8, "Unexpected character '?'"}] =
               errors("{% doc ? }} a")
    end

    test "an end tag closes its block even if an inner block is open" do
      assert errors("{% for i in z %}{% if i %}{% endfor %}{{ b | }}") ==
               [{1, 17, "Expected 'endif'"}, {1, 44, "Filter expected"}]

      # The `for` takes the `else`
      assert errors("{% if a %}{% for i in z %}{% capture x %}{% else %}b{% endif %}") ==
               [{1, 11, "Expected endfor"}, {1, 27, "Expected endcapture"}]

      assert errors("{% liquid\n  for i in z\n  if i\n  endfor\n  echo |\n%}") |> hd() ==
               {3, 3, "Expected 'endif'"}
    end

    test "a malformed raw inside a comment is reported once" do
      assert errors("{% comment %}{% raw ? %}{% endraw %}{% endcomment %}") ==
               [{1, 21, "Unexpected character '?'"}]
    end

    test "a block opened in a liquid tag ends with it" do
      assert errors("{% for i in z %}{% liquid\n  if x %}{% endfor %}{{ b | }}") ==
               [{2, 3, "Expected 'endif'"}, {2, 27, "Filter expected"}]

      assert errors("{% if a %}{% liquid\n  comment\n x %}{% endif %}{{ b | }}") ==
               [{2, 3, "Comment tag not terminated"}, {3, 22, "Filter expected"}]
    end

    test "a body is not parsed again when the tag fails after it" do
      assert errors("{% if a %}{{ b | }}{% elsif %}{{ c | }}") ==
               [
                 {1, 1, "Expected 'endif'"},
                 {1, 16, "Filter expected"},
                 {1, 29, "Argument expected"},
                 {1, 36, "Filter expected"}
               ]
    end

    test "nested blocks that fail after their body take linear time" do
      for {open, close} <- [
            {"{% if a %}", "{% elsif %}"},
            {"{% if a %}", "{% elsif %}x{% endif %}"},
            {"{% case a %}{% when 1 %}", "{% when %}"},
            {"{% case a %}{% when 1 %}", "{% when 1 2 %}{% endcase %}"},
            {"{% case a %}{% when 1 %}", "{% else 1 %}"},
            {"{% case a %}{% when 1 %}", "{% endcase 1 %}"},
            {"{% if a %}{% comment %}", "{% raw ? %}{% endcomment %}"}
          ] do
        template = String.duplicate(open, 2_000) <> String.duplicate(close, 2_000)
        {time, {:error, _}} = :timer.tc(fn -> Solid.parse(template) end)
        assert time < 1_000_000, "#{inspect(open)} took #{div(time, 1000)}ms"
      end
    end

    test "unclosed blocks take linear time" do
      for open <- ["{% unless x %}", "{% for i in z %}\n", "{% comment %}", "{% raw %}"],
          ending <- ["", "{% raw ? %}"] do
        template = String.duplicate(open, 4_000) <> ending
        {time, {:error, _}} = :timer.tc(fn -> Solid.parse(template) end)
        assert time < 1_000_000, "#{inspect(open)} took #{div(time, 1000)}ms"
      end
    end
  end

  describe "parse/1 errors with custom tags" do
    defmodule OptionalEndTag do
      @behaviour Solid.Tag

      # `{% note %}` is valid with or without `{% endnote %}`
      @impl true
      def parse("note", loc, context) do
        {:ok, _tokens, context} = Solid.Lexer.tokenize_tag_end(context)

        case Parser.parse_until(context, "endnote", "Expected endnote") do
          {:ok, _body, _tag_name, _tokens, context} ->
            {:ok, %Solid.Text{loc: loc, text: "b"}, context}

          {:error, _reason, _loc} ->
            {:ok, %Solid.Text{loc: loc, text: "n"}, context}
        end
      end
    end

    # Custom block tag written for `parse_until/3`, matching on its exact error
    defmodule ParseUntilTag do
      @behaviour Solid.Tag

      @impl true
      def parse("until", loc, context) do
        {:ok, _tokens, context} = Solid.Lexer.tokenize_tag_end(context)

        case Parser.parse_until(context, "enduntil", "Expected enduntil") do
          {:ok, _body, _tag_name, _tokens, context} ->
            {:ok, %Solid.Text{loc: loc, text: ""}, context}

          {:error, reason, loc} ->
            {:error, reason, loc}
        end
      end
    end

    # Parses its body one entry at a time
    defmodule ParseEntryTag do
      @behaviour Solid.Tag

      @impl true
      def parse("entry", loc, context) do
        {:ok, _tokens, context} = Solid.Lexer.tokenize_tag_end(context)

        case Parser.parse_liquid_entry(context) do
          {:ok, _entries, _context} -> {:ok, %Solid.Text{loc: loc, text: ""}, context}
          {:error, reason, loc, _context} -> {:error, reason, loc}
          :ok -> {:error, "Expected an entry", Map.from_struct(loc)}
        end
      end
    end

    defmodule NestedParseTag do
      @behaviour Solid.Tag

      @impl true
      def parse("nested", loc, context) do
        {:ok, _tokens, context} = Solid.Lexer.tokenize_tag_end(context)
        {:error, [_, _]} = Parser.parse("{% if a %}{{ b | }}")
        {:ok, %Solid.Text{loc: loc, text: "nested"}, context}
      end
    end

    setup do
      tags =
        Map.merge(Solid.Tag.default_tags(), %{
          "myblock" => CustomTags.CustomBrackedWrappedTag,
          "note" => OptionalEndTag,
          "until" => ParseUntilTag,
          "entry" => ParseEntryTag,
          "nested" => NestedParseTag
        })

      %{opts: [tags: tags]}
    end

    test "parse_block/3 reports errors as a built-in tag does", %{opts: opts} do
      assert errors("x {% myblock %}{{ a | }}", opts) ==
               [{1, 3, "Expected endmyblock"}, {1, 21, "Filter expected"}]

      assert errors("{% if a %}{% myblock %}{{ b | }}{% endmyblock %}{% endif %}", opts) ==
               [{1, 29, "Filter expected"}]
    end

    test "parse_until/3 stops at the first error", %{opts: opts} do
      assert errors("x {% until %}a", opts) == [{1, 3, "Expected enduntil"}]

      assert errors("{% if a %}{% until %}{{ b | }}{% enduntil %}{% endif %}", opts) ==
               [{1, 27, "Filter expected"}, {1, 31, "Unexpected tag 'enduntil'"}]
    end

    test "an error is not lost when a tag discards the context it got", %{opts: opts} do
      assert [{1, 25, "Argument expected"} | _] =
               errors("{{ a }}{% entry %}{% if %}{% endif %}", opts)

      assert {1, 27, "Filter expected"} in errors(
               "{% entry %}{% if a %}{{ b | }}{% endif %}",
               opts
             )
    end

    test "unclosed parse_block/3 blocks take linear time", %{opts: opts} do
      template = String.duplicate("{% myblock %}", 4_000)
      {time, {:error, _}} = :timer.tc(fn -> Solid.parse(template, opts) end)
      assert time < 1_000_000, "took #{div(time, 1000)}ms"
    end

    test "nested parse_until/3 blocks that fail don't take exponential time", %{opts: opts} do
      for open <- ["{% until %}", "{% if a %}{% until %}", "{% until %}{% myblock %}"] do
        template = String.duplicate(open, 200) <> "{% if %}"
        {time, {:error, _}} = :timer.tc(fn -> Solid.parse(template, opts) end)
        assert time < 1_000_000, "#{inspect(open)} took #{div(time, 1000)}ms"
      end
    end

    test "a tag can handle a missing end tag", %{opts: opts} do
      assert {:ok, [_if]} = Parser.parse("{% if a %}{% note %}{% endif %}", opts)
      assert {:ok, [_, _]} = Parser.parse("{% note %}{% note %}", opts)

      assert errors("{% if a %}{% note %}{{ b | }}{% endif %}", opts) ==
               [{1, 26, "Filter expected"}]
    end

    test "a tag can parse another template", %{opts: opts} do
      assert {:ok, [_if]} = Parser.parse("{% if a %}{% nested %}{% endif %}", opts)

      assert errors("{% if a %}{{ b | }}{% nested %}", opts) ==
               [{1, 1, "Expected 'endif'"}, {1, 16, "Filter expected"}]
    end
  end
end
