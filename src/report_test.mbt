///|
test "markdown and json reports reflect exact weight, variance, and blocked states deterministically" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let parcels = @freight_invoice_checker.parse_parcels_csv(
    "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\n001,A,40,30,50,cm,5,kg\n001,B,20,20,20,cm,8.01,kg\n",
  )
  let headers = @freight_invoice_checker.parse_invoice_headers_csv(
    "invoice_id,shipment_id,currency,stated_total_cents\n001,001,USD,13007\n1,1,USD,900\n",
  )
  let lines = @freight_invoice_checker.parse_charge_lines_csv(
    "invoice_id,line_key,charge_type,currency,amount_cents\n001,F01,BASE_FREIGHT,USD,12000\n001,F02,FUEL_SURCHARGE,USD,1500\n001,F03,REBATE,USD,-500\n1,F01,BASE_FREIGHT,USD,900\n",
  )
  let report = @freight_invoice_checker.audit_all(rule, parcels, headers, lines)
  let md = @freight_invoice_checker.render_markdown_report(report)
  let js = @freight_invoice_checker.render_json_report(report)

  assert_true(md.contains("20.5 kg"))
  assert_true(md.contains("14 kg"))
  assert_true(md.contains("+7 cents"))
  assert_true(md.contains("| `001` | USD | VARIANCE_FOUND | 13007 | 13000 |"))
  assert_true(md.contains("| `1` | USD | MATCHED | 900 | 900 |"))
  assert_true(js.contains("\"chargeable_mg\":20500000"))
  assert_true(js.contains("\"consolidated_chargeable_mg\":14000000"))
  assert_true(js.contains("\"variance_cents\":7"))
}

///|
test "P1 regression: render_json_report escapes all U+0000..U+001F control characters, quotes, and backslashes" {
  // Build an invoice_id containing A + U+0001 + B (exact GPT counterexample) and another containing all U+0000..U+001F
  let ctrl_buf = StringBuilder()
  ctrl_buf.write_char('X')
  let mut code : Int32 = 0
  while code < 0x20 {
    ctrl_buf.write_char(Int32::unsafe_to_char(code))
    code += 1
  }
  ctrl_buf.write_string("\"\\Y")
  let all_ctrl_id = ctrl_buf.to_string()

  let a1b_buf = StringBuilder()
  a1b_buf.write_char('A')
  a1b_buf.write_char(Int32::unsafe_to_char(0x01))
  a1b_buf.write_char('B')
  let a1b_id = a1b_buf.to_string()

  let headers : Array[@freight_invoice_checker.InvoiceHeaderInput] = [
    {
      source_row: 1,
      invoice_id: a1b_id,
      shipment_id: "S1",
      currency: "USD",
      stated_total_cents: Some(100L),
      raw_total: "100",
    },
    {
      source_row: 2,
      invoice_id: all_ctrl_id,
      shipment_id: "S2",
      currency: "USD",
      stated_total_cents: Some(200L),
      raw_total: "200",
    },
  ]
  let lines : Array[@freight_invoice_checker.ChargeLineInput] = [
    {
      source_row: 1,
      invoice_id: a1b_id,
      line_key: "F01",
      charge_type: "BASE",
      currency: "USD",
      amount_cents: Some(100L),
      raw_amount: "100",
    },
    {
      source_row: 2,
      invoice_id: all_ctrl_id,
      line_key: "F01",
      charge_type: "BASE",
      currency: "USD",
      amount_cents: Some(200L),
      raw_amount: "200",
    },
  ]
  let report = @freight_invoice_checker.audit_all(
    @freight_invoice_checker.default_cm_kg_rule(),
    [],
    headers,
    lines,
  )
  let js = @freight_invoice_checker.render_json_report(report)

  // Verify no raw ASCII control character (< 0x20) exists anywhere in JSON output
  for ch in js.to_array() {
    assert_true(ch.to_int() >= 0x20)
  }
  assert_true(js.contains("A\\u0001B"))
  assert_true(js.contains("\\u0000"))
  assert_true(js.contains("\\b"))
  assert_true(js.contains("\\f"))
  assert_true(js.contains("\\n"))
  assert_true(js.contains("\\r"))
  assert_true(js.contains("\\t"))
  assert_true(js.contains("\\u001f"))
  assert_true(js.contains("\\\"\\\\Y"))
}
