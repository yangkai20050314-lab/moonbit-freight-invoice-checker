///|
test "csv parser preserves leading zeros, handles quotes, CRLF, and rejects formula or blank silently becoming zero" {
  let raw_parcels = "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\r\n" +
    "\"001\",A,40,30,50,cm,5,kg\r\n" +
    "001,B,20,20,20,cm,8.01,kg\r\n" +
    "002,C,,30,50,cm,5,kg\r\n"
  let parcels = @freight_invoice_checker.parse_parcels_csv(raw_parcels)
  assert_eq(parcels.length(), 3)
  assert_eq(parcels[0].source_row, 2)
  assert_eq(parcels[0].shipment_id, "001")
  assert_eq(parcels[0].length_centi, Some(4000L))
  assert_eq(parcels[1].actual_mg, Some(8_010_000L))
  // Missing length stays None (never filled with 0)
  assert_eq(parcels[2].length_centi, None)

  // Strict decimal parser rejects formula injection, garbage, double dots, and excess precision
  assert_eq(
    @freight_invoice_checker.parse_decimal_scaled("=1+2", 2, true),
    None,
  )
  assert_eq(@freight_invoice_checker.parse_decimal_scaled("", 2, true), None)
  assert_eq(
    @freight_invoice_checker.parse_decimal_scaled("12.345", 2, true),
    None,
  )
  assert_eq(
    @freight_invoice_checker.parse_decimal_scaled("1.2.3", 2, true),
    None,
  )
  assert_eq(
    @freight_invoice_checker.parse_decimal_scaled("-5.00", 2, true),
    Some(-500L),
  )
  assert_eq(
    @freight_invoice_checker.parse_decimal_scaled("-5.00", 2, false),
    None,
  )
  assert_eq(
    @freight_invoice_checker.parse_exact_int64("13007", true),
    Some(13007L),
  )
  assert_eq(
    @freight_invoice_checker.parse_exact_int64("-500", true),
    Some(-500L),
  )
}

///|
test "csv invoice headers and charge lines retain text IDs and raw amounts on parse failure" {
  let raw_headers = "invoice_id,shipment_id,currency,stated_total_cents\n001,001,USD,13000\n1,1,USD,900\n"
  let raw_lines = "invoice_id,line_key,charge_type,currency,amount_cents\n001,F01,BASE_FREIGHT,USD,12000\n001,F02,FUEL,USD,=SUM(A1)\n"
  let headers = @freight_invoice_checker.parse_invoice_headers_csv(raw_headers)
  let lines = @freight_invoice_checker.parse_charge_lines_csv(raw_lines)
  assert_eq(headers.length(), 2)
  assert_eq(headers[0].invoice_id, "001")
  assert_eq(headers[1].invoice_id, "1")
  assert_eq(lines.length(), 2)
  assert_eq(lines[1].amount_cents, None)
  assert_eq(lines[1].raw_amount, "=SUM(A1)")
}

///|
test "P1 regression: malformed CSV quotes block reconciliation while valid quotes and multiline fields succeed" {
  // Unclosed quote on amount field MUST block invoice Z (never silently parse as 5)
  let h = @freight_invoice_checker.parse_invoice_headers_csv("Z,S,USD,5")
  let l_unclosed = @freight_invoice_checker.parse_charge_lines_csv(
    "Z,A,k,USD,\"5",
  )
  let (rep_unclosed, _) = @freight_invoice_checker.audit_invoices(h, l_unclosed)
  assert_eq(rep_unclosed[0].status, @freight_invoice_checker.Blocked)
  assert_eq(rep_unclosed[0].detail_sum_cents, None)
  assert_eq(
    rep_unclosed[0].issues[0].code,
    @freight_invoice_checker.InvalidAmount,
  )

  // Trailing garbage after closing quote MUST block
  let l_garbage = @freight_invoice_checker.parse_charge_lines_csv(
    "Z,A,k,USD,\"5\"abc",
  )
  let (rep_garbage, _) = @freight_invoice_checker.audit_invoices(h, l_garbage)
  assert_eq(rep_garbage[0].status, @freight_invoice_checker.Blocked)

  // Bare quote inside unquoted field MUST block
  let l_bare = @freight_invoice_checker.parse_charge_lines_csv("Z,A,k,USD,5\"0")
  let (rep_bare, _) = @freight_invoice_checker.audit_invoices(h, l_bare)
  assert_eq(rep_bare[0].status, @freight_invoice_checker.Blocked)

  // Valid quoted fields (including escaped quotes and multiline description) MUST pass
  let l_valid = @freight_invoice_checker.parse_charge_lines_csv(
    "\"Z\",\"A\",\"fuel \"\"adj\"\"\nline2\",\"USD\",\"5\"",
  )
  let (rep_valid, _) = @freight_invoice_checker.audit_invoices(h, l_valid)
  assert_eq(rep_valid[0].status, @freight_invoice_checker.Matched)
  assert_eq(rep_valid[0].detail_sum_cents, Some(5L))
  assert_eq(rep_valid[0].variance_cents, Some(0L))
}

///|
test "P1 regression: full Int64 boundary parsing and formatting around MIN_INT64 and MAX_INT64" {
  // Exact Int64 bounds and immediate out-of-range neighbors
  assert_eq(
    @freight_invoice_checker.parse_exact_int64("9223372036854775807", true),
    Some(9_223_372_036_854_775_807L),
  )
  assert_eq(
    @freight_invoice_checker.parse_exact_int64("9223372036854775808", true),
    None,
  )
  assert_eq(
    @freight_invoice_checker.parse_exact_int64("-9223372036854775808", true),
    Some(-9_223_372_036_854_775_808L),
  )
  assert_eq(
    @freight_invoice_checker.parse_exact_int64("-9223372036854775807", true),
    Some(-9_223_372_036_854_775_807L),
  )
  assert_eq(
    @freight_invoice_checker.parse_exact_int64("-9223372036854775809", true),
    None,
  )

  // Scaled decimal parsing at MIN_INT64
  assert_eq(
    @freight_invoice_checker.parse_decimal_scaled(
      "-92233720368547758.08", 2, true,
    ),
    Some(-9_223_372_036_854_775_808L),
  )
  assert_eq(
    @freight_invoice_checker.parse_decimal_scaled(
      "-92233720368547758.09", 2, true,
    ),
    None,
  )

  // Formatting extreme Int64 values without two's complement negation overflow
  assert_eq(
    @freight_invoice_checker.format_cents(-9_223_372_036_854_775_808L),
    "-92233720368547758.08",
  )
  assert_eq(
    @freight_invoice_checker.format_cents(9_223_372_036_854_775_807L),
    "92233720368547758.07",
  )
  assert_eq(@freight_invoice_checker.format_cents(-5L), "-0.05")
  assert_eq(@freight_invoice_checker.format_cents(0L), "0.00")
  assert_eq(
    @freight_invoice_checker.format_mg_as_kg(-9_223_372_036_854_775_808L),
    "-9223372036854.775808",
  )
}
