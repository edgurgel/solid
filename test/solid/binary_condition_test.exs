defmodule Solid.BinaryConditionTest do
  use ExUnit.Case, async: true
  alias Solid.Literal.{Blank, Empty}

  import Solid.BinaryCondition

  describe "eval/2" do
    test "numbers and comparison operators" do
      assert eval({1, :==, 1}) == {:ok, true}
      assert eval({1, :!=, 2}) == {:ok, true}
      assert eval({1, :<>, 2}) == {:ok, true}
      assert eval({1, :<, 2}) == {:ok, true}
      assert eval({2, :>, 1}) == {:ok, true}
      assert eval({1, :>=, 1}) == {:ok, true}
      assert eval({2, :>=, 1}) == {:ok, true}
      assert eval({1, :<=, 2}) == {:ok, true}
      assert eval({1, :<=, 1}) == {:ok, true}
      assert eval({1, :>, -2}) == {:ok, true}
      assert eval({-2, :<, 2}) == {:ok, true}
      assert eval({1.0, :>, -1.0}) == {:ok, true}
      assert eval({-1.0, :<, 1.0}) == {:ok, true}

      assert eval({1, :==, 2}) == {:ok, false}
      assert eval({1, :!=, 1}) == {:ok, false}
      assert eval({1, :<>, 1}) == {:ok, false}
      assert eval({1, :<, 0}) == {:ok, false}
      assert eval({2, :>, 4}) == {:ok, false}
      assert eval({1, :>=, 3}) == {:ok, false}
      assert eval({2, :>=, 4}) == {:ok, false}
      assert eval({1, :<=, 0}) == {:ok, false}
    end

    test "literals" do
      assert eval({%{}, :==, %Empty{}}) == {:ok, true}
      assert eval({%Empty{}, :==, %{}}) == {:ok, true}
      assert eval({%{}, :==, %Blank{}}) == {:ok, true}
      assert eval({%Blank{}, :==, %{}}) == {:ok, true}

      assert eval({[], :==, %Empty{}}) == {:ok, true}
      assert eval({%Empty{}, :==, []}) == {:ok, true}
      assert eval({[], :==, %Blank{}}) == {:ok, true}
      assert eval({%Blank{}, :==, []}) == {:ok, true}

      assert eval({"", :==, %Empty{}}) == {:ok, true}
      assert eval({%Empty{}, :==, ""}) == {:ok, true}
      assert eval({"", :==, %Blank{}}) == {:ok, true}
      assert eval({%Blank{}, :==, ""}) == {:ok, true}

      assert eval({nil, :==, %Empty{}}) == {:ok, false}
      assert eval({%Empty{}, :==, nil}) == {:ok, false}
      assert eval({nil, :==, %Blank{}}) == {:ok, true}
      assert eval({%Blank{}, :==, nil}) == {:ok, true}

      assert eval({false, :==, %Empty{}}) == {:ok, false}
      assert eval({%Empty{}, :==, false}) == {:ok, false}
      assert eval({false, :==, %Blank{}}) == {:ok, true}
      assert eval({%Blank{}, :==, false}) == {:ok, true}

      assert eval({true, :==, %Empty{}}) == {:ok, false}
      assert eval({true, :==, %Blank{}}) == {:ok, false}

      assert eval({" \t ", :==, %Empty{}}) == {:ok, false}
      assert eval({%Empty{}, :==, " \t "}) == {:ok, false}
      assert eval({" \t ", :==, %Blank{}}) == {:ok, true}
      assert eval({%Blank{}, :==, " \t "}) == {:ok, true}
    end

    test "blank and empty with <, <=, > and >= are false" do
      for literal <- [%Blank{}, %Empty{}],
          op <- [:<, :<=, :>, :>=],
          value <- [1, -1, 1.5, "", "a", nil, false, true, [], %{}, literal] do
        assert eval({literal, op, value}) == {:ok, false}
        assert eval({value, op, literal}) == {:ok, false}
      end
    end

    test "blank and empty are never equal to each other or themselves" do
      for left <- [%Blank{}, %Empty{}], right <- [%Blank{}, %Empty{}] do
        assert eval({left, :==, right}) == {:ok, false}
        assert eval({left, :!=, right}) == {:ok, true}
        assert eval({left, :<>, right}) == {:ok, true}
      end
    end

    test "literals negated" do
      for op <- [:!=, :<>] do
        for {value, blank?, empty?} <- [
              {nil, true, false},
              {false, true, false},
              {true, false, false},
              {"", true, true},
              {" ", true, false},
              {"x", false, false},
              {[], true, true},
              {["a"], false, false},
              {%{}, true, true},
              {%{"a" => 1}, false, false},
              {0, false, false},
              {1, false, false}
            ] do
          assert eval({value, op, %Blank{}}) == {:ok, not blank?}
          assert eval({%Blank{}, op, value}) == {:ok, not blank?}
          assert eval({value, op, %Empty{}}) == {:ok, not empty?}
          assert eval({%Empty{}, op, value}) == {:ok, not empty?}
        end
      end
    end

    test "contains" do
      assert eval({"jose", :contains, "o"}) == {:ok, true}
      assert eval({"jose", :contains, "jose"}) == {:ok, true}

      assert eval({"jose", :contains, "john"}) == {:ok, false}
    end

    test "contains is false when either side is nil or false" do
      assert eval({[1, false], :contains, false}) == {:ok, false}
      assert eval({[1, nil], :contains, nil}) == {:ok, false}
      assert eval({"false", :contains, false}) == {:ok, false}
      assert eval({%{"a" => 1}, :contains, false}) == {:ok, false}
      assert eval({false, :contains, "a"}) == {:ok, false}
      assert eval({nil, :contains, "a"}) == {:ok, false}
    end

    test "contains with a string on the left reads the right side as text" do
      assert eval({"a1..2", :contains, 1..2//1}) == {:ok, true}
      assert eval({"3..1", :contains, 3..1//1}) == {:ok, true}
      assert eval({"a", :contains, 1..2//1}) == {:ok, false}
      assert eval({"x[1, 2]", :contains, [1, 2]}) == {:ok, true}
      assert eval({"[nil]", :contains, [nil]}) == {:ok, true}
      assert eval({"ab", :contains, ["a", "b"]}) == {:ok, false}
      assert eval({~s(x{"a"=>1}), :contains, %{"a" => 1}}) == {:ok, true}
      assert eval({"foo", :contains, %{"a" => 1}}) == {:ok, false}
      assert eval({"1.5", :contains, 1.5}) == {:ok, true}
      assert eval({"1.5", :contains, Decimal.new("1.5")}) == {:ok, true}
    end

    test "contains on a map checks its keys" do
      assert eval({%{"foo" => "bar"}, :contains, "foo"}) == {:ok, true}
      assert eval({%{"foo" => "bar"}, :contains, "bar"}) == {:ok, false}
      assert eval({%{}, :contains, "foo"}) == {:ok, false}
    end

    test "contains on a range checks its integers" do
      for v <- [1, 2, 3], do: assert(eval({1..3//1, :contains, v}) == {:ok, true})
      for v <- [0, 4, -1], do: assert(eval({1..3//1, :contains, v}) == {:ok, false})
      assert eval({2..2//1, :contains, 2}) == {:ok, true}
      assert eval({3..1//1, :contains, 2}) == {:ok, false}
      assert eval({1..1_000_000_000_000//1, :contains, 999_999_999_999}) == {:ok, true}
    end

    test "contains on a range with a step other than 1 checks the integers it steps through" do
      assert eval({1..7//3, :contains, 4}) == {:ok, true}
      assert eval({1..7//3, :contains, 5}) == {:ok, false}
      assert eval({3..1//-1, :contains, 2}) == {:ok, true}
      assert eval({1..7//3, :contains, 4.0}) == {:ok, false}
    end

    test "contains on a range checks numbers against its bounds" do
      assert eval({1..3//1, :contains, 2.5}) == {:ok, true}
      assert eval({1..3//1, :contains, 3.0}) == {:ok, true}
      assert eval({1..3//1, :contains, 3.5}) == {:ok, false}
      assert eval({1..3//1, :contains, 0.5}) == {:ok, false}
      assert eval({3..1//1, :contains, 2.0}) == {:ok, false}
      assert eval({1..3//1, :contains, Decimal.new("2.5")}) == {:ok, true}
      assert eval({1..3//1, :contains, Decimal.new("3.5")}) == {:ok, false}
      assert eval({1..3//1, :contains, Decimal.new("NaN")}) == {:ok, false}
    end

    test "contains on a range is false for anything but a number" do
      for v <- ["2", true, nil, [2], %{"a" => 2}, 1..2//1, %Solid.Literal.Empty{}] do
        assert eval({1..3//1, :contains, v}) == {:ok, false}
      end
    end

    test "maps are equal by value and have no order" do
      map = %{"a" => 1, "b" => [1, 2]}

      assert eval({map, :==, %{"b" => [1, 2], "a" => 1}}) == {:ok, true}
      assert eval({map, :==, %{"a" => 1.0, "b" => [1.0, 2]}}) == {:ok, true}
      assert eval({map, :==, %{"a" => 2}}) == {:ok, false}
      assert eval({map, :!=, map}) == {:ok, false}
      assert eval({map, :!=, 1}) == {:ok, true}
      assert eval({1, :<>, map}) == {:ok, true}
      assert eval({[1, map], :contains, map}) == {:ok, true}
      assert eval({[1, map], :contains, %{"a" => 2}}) == {:ok, false}

      for op <- [:<, :<=, :>, :>=] do
        assert eval({map, op, map}) == {:ok, false}
        assert eval({map, op, 1}) == {:ok, false}
        assert eval({1, op, map}) == {:ok, false}
      end
    end

    test "number and string" do
      assert eval({1, :<, "jose"}) == {:error, "comparison of Integer with String failed"}
      assert eval({"jose", :<, 1}) == {:error, "comparison of String with 1 failed"}

      assert eval({1, :==, "jose"}) == {:ok, false}

      assert eval({1.0, :<, "jose"}) == {:error, "comparison of Float with String failed"}
      assert eval({"jose", :<, 1.0}) == {:error, "comparison of String with 1.0 failed"}
      assert eval({"1.5", :>=, 1.0e20}) == {:error, "comparison of String with 1.0e+20 failed"}
      assert eval({1.0, :==, "jose"}) == {:ok, false}
    end

    test "values without an order are false with <, <=, > and >=" do
      values = [nil, true, false, [], [1], %{"a" => 1}, 1..3//1]
      others = [1, 1.5, Decimal.new("1.5"), "a", ~D[2024-01-02]]

      for v1 <- values, v2 <- values ++ others, op <- [:<, :<=, :>, :>=] do
        assert eval({v1, op, v2}) == {:ok, false}
        assert eval({v2, op, v1}) == {:ok, false}
      end
    end

    test "strings compare with strings" do
      assert eval({"a", :<, "b"}) == {:ok, true}
      assert eval({"a", :>=, "a"}) == {:ok, true}
      assert eval({"10", :>, "9"}) == {:ok, false}
    end

    test "dates of the same type compare chronologically" do
      # The earlier value has the later day, hour or minute
      for {earlier, later} <- [
            {~D[2023-12-31], ~D[2024-01-01]},
            {~N[2023-12-31 10:00:00], ~N[2024-01-01 09:00:00]},
            {~U[2023-12-31 10:00:00Z], ~U[2024-01-01 09:00:00Z]},
            {~T[09:59:00], ~T[10:00:00]}
          ] do
        assert eval({earlier, :<, later}) == {:ok, true}
        assert eval({earlier, :<=, earlier}) == {:ok, true}
        assert eval({earlier, :>, later}) == {:ok, false}
        assert eval({later, :>=, earlier}) == {:ok, true}
      end

      assert eval({~D[2023-12-31], :<, ~U[2024-01-01 09:00:00Z]}) == {:ok, false}
    end

    test "decimals compare by value" do
      decimal = Decimal.new("19.90")

      assert eval({decimal, :==, 19.9}) == {:ok, true}
      assert eval({decimal, :==, Decimal.new("19.9")}) == {:ok, true}
      assert eval({decimal, :!=, 19}) == {:ok, true}
      assert eval({decimal, :<, 100}) == {:ok, true}
      assert eval({20, :>, decimal}) == {:ok, true}
      assert eval({decimal, :>=, 19.9}) == {:ok, true}
      assert eval({decimal, :<=, 19}) == {:ok, false}
    end

    test "NaN is unordered and equals nothing" do
      nan = %Decimal{coef: :NaN}
      inf = %Decimal{coef: :inf}

      for {v1, v2} <- [{nan, nan}, {nan, 1}, {1.5, nan}, {nan, inf}, {inf, nan}],
          op <- [:==, :<, :<=, :>, :>=] do
        assert eval({v1, op, v2}) == {:ok, false}
      end

      assert eval({nan, :!=, nan}) == {:ok, true}
      assert eval({nan, :<>, nan}) == {:ok, true}
      assert eval({1, :!=, nan}) == {:ok, true}
    end

    test "decimals against strings and nil" do
      decimal = Decimal.new("19.9")

      assert eval({decimal, :==, "19.9"}) == {:ok, false}
      assert eval({decimal, :>, nil}) == {:ok, false}
      assert eval({nil, :<, decimal}) == {:ok, false}

      assert eval({decimal, :<, "20"}) ==
               {:error, "comparison of Decimal with String failed"}

      assert eval({"20", :>, decimal}) ==
               {:error, "comparison of String with Decimal failed"}
    end
  end
end
