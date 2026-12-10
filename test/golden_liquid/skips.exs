# Golden Liquid tags whose cases are skipped, for features Solid does not
# implement, each with its reason.
#
# A lax case with a twin named "<name>, strict2" is also skipped without being
# listed here: Solid parses strictly and follows the strict2 twin.
%{
  tags: %{
    "include tag" => "not implemented, use the render tag"
  }
}
