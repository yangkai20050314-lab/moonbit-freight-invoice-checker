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
