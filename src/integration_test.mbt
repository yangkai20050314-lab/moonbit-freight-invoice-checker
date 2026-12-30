///|
test "end-to-end CSV pipeline covers T1..T7 and stays invariant under full-table row reversal" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()

  let parcels_fwd = "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\n" +
    "001,A,40,30,50,cm,5,kg\n" +
    "001,B,20,20,20,cm,8.01,kg\n" +
    "1,C,20,20,20,cm,8.01,kg\n" +
    "SHP-MISSING-LEN,D,,30,50,cm,5,kg\n"

  let parcels_rev = "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\n" +
    "SHP-MISSING-LEN,D,,30,50,cm,5,kg\n" +
    "1,C,20,20,20,cm,8.01,kg\n" +
    "001,B,20,20,20,cm,8.01,kg\n" +
    "001,A,40,30,50,cm,5,kg\n"

  let headers_fwd = "invoice_id,shipment_id,currency,stated_total_cents\n" +
    "001,001,USD,13007\n" +
    "1,1,USD,900\n" +
    "INV-DUP,001,USD,13000\n" +
    "INV-CONFLICT,001,USD,13000\n" +
    "INV-MIXED-FX,001,USD,13000\n"

  let headers_rev = "invoice_id,shipment_id,currency,stated_total_cents\n" +
    "INV-MIXED-FX,001,USD,13000\n" +
    "INV-CONFLICT,001,USD,13000\n" +
    "INV-DUP,001,USD,13000\n" +
    "1,1,USD,900\n" +
    "001,001,USD,13007\n"

  let charges_fwd = "invoice_id,line_key,charge_type,currency,amount_cents\n" +
    "001,F01,BASE_FREIGHT,USD,12000\n" +
    "001,F02,FUEL_SURCHARGE,USD,1500\n" +
    "001,F03,REBATE,USD,-500\n" +
    "1,F01,BASE_FREIGHT,USD,900\n" +
    "INV-DUP,F01,BASE_FREIGHT,USD,12000\n" +
    "INV-DUP,F02,FUEL_SURCHARGE,USD,1500\n" +
    "INV-DUP,F02,FUEL_SURCHARGE,USD,1500\n" +
    "INV-DUP,F03,REBATE,USD,-500\n" +
    "INV-CONFLICT,F01,BASE_FREIGHT,USD,12000\n" +
    "INV-CONFLICT,F02,FUEL_SURCHARGE,USD,1500\n" +
    "INV-CONFLICT,F02,FUEL_SURCHARGE,USD,1500\n" +
    "INV-CONFLICT,F02,FUEL_SURCHARGE,USD,1600\n" +
    "INV-CONFLICT,F03,REBATE,USD,-500\n" +
    "INV-MIXED-FX,F01,BASE_FREIGHT,USD,12000\n" +
    "INV-MIXED-FX,F02,FUEL_SURCHARGE,EUR,1500\n" +
    "INV-MIXED-FX,F03,REBATE,USD,-500\n"

  let charges_rev = "invoice_id,line_key,charge_type,currency,amount_cents\n" +
    "INV-MIXED-FX,F03,REBATE,USD,-500\n" +
    "INV-MIXED-FX,F02,FUEL_SURCHARGE,EUR,1500\n" +
    "INV-MIXED-FX,F01,BASE_FREIGHT,USD,12000\n" +
    "INV-CONFLICT,F03,REBATE,USD,-500\n" +
    "INV-CONFLICT,F02,FUEL_SURCHARGE,USD,1600\n" +
    "INV-CONFLICT,F02,FUEL_SURCHARGE,USD,1500\n" +
    "INV-CONFLICT,F02,FUEL_SURCHARGE,USD,1500\n" +
    "INV-CONFLICT,F01,BASE_FREIGHT,USD,12000\n" +
    "INV-DUP,F03,REBATE,USD,-500\n" +
    "INV-DUP,F02,FUEL_SURCHARGE,USD,1500\n" +
    "INV-DUP,F02,FUEL_SURCHARGE,USD,1500\n" +
    "INV-DUP,F01,BASE_FREIGHT,USD,12000\n" +
    "1,F01,BASE_FREIGHT,USD,900\n" +
    "001,F03,REBATE,USD,-500\n" +
    "001,F02,FUEL_SURCHARGE,USD,1500\n" +
    "001,F01,BASE_FREIGHT,USD,12000\n"

  let r_fwd = @freight_invoice_checker.audit_all(
    rule,
    @freight_invoice_checker.parse_parcels_csv(parcels_fwd),
    @freight_invoice_checker.parse_invoice_headers_csv(headers_fwd),
    @freight_invoice_checker.parse_charge_lines_csv(charges_fwd),
  )
  let r_rev = @freight_invoice_checker.audit_all(
    rule,
    @freight_invoice_checker.parse_parcels_csv(parcels_rev),
    @freight_invoice_checker.parse_invoice_headers_csv(headers_rev),
    @freight_invoice_checker.parse_charge_lines_csv(charges_rev),
  )

  // JSON summaries contain only canonical figures, verdicts, and counts; must be byte-identical!
  let json_fwd = @freight_invoice_checker.render_json_report(r_fwd)
  let json_rev = @freight_invoice_checker.render_json_report(r_rev)
  assert_eq(json_fwd, json_rev)

  // Verify all 3 shipments: "001" => 20.5 kg (ref 14 kg), "1" => 8.5 kg, "SHP-MISSING-LEN" => BLOCKED
  assert_eq(r_fwd.shipments.length(), 3)
  assert_eq(r_fwd.shipments[0].shipment_id, "001")
  assert_eq(r_fwd.shipments[0].chargeable_mg, Some(20_500_000L))
  assert_eq(r_fwd.shipments[0].consolidated_chargeable_mg, Some(14_000_000L))
  assert_eq(r_fwd.shipments[1].shipment_id, "1")
  assert_eq(r_fwd.shipments[1].chargeable_mg, Some(8_500_000L))
  assert_eq(r_fwd.shipments[2].shipment_id, "SHP-MISSING-LEN")
  assert_eq(r_fwd.shipments[2].status, @freight_invoice_checker.Blocked)
  assert_eq(r_fwd.shipments[2].chargeable_mg, None)

  // Verify all 5 invoices in lexicographical order: "001", "1", "INV-CONFLICT", "INV-DUP", "INV-MIXED-FX"
  assert_eq(r_fwd.invoices.length(), 5)
  assert_eq(r_fwd.invoices[0].invoice_id, "001")
  assert_eq(r_fwd.invoices[0].status, @freight_invoice_checker.VarianceFound)
  assert_eq(r_fwd.invoices[0].variance_cents, Some(7L))

  assert_eq(r_fwd.invoices[1].invoice_id, "1")
  assert_eq(r_fwd.invoices[1].status, @freight_invoice_checker.Matched)
  assert_eq(r_fwd.invoices[1].detail_sum_cents, Some(900L))

  assert_eq(r_fwd.invoices[2].invoice_id, "INV-CONFLICT")
  assert_eq(r_fwd.invoices[2].status, @freight_invoice_checker.Blocked)
  assert_eq(r_fwd.invoices[2].detail_sum_cents, None)
  assert_eq(r_fwd.invoices[2].uncontested_sum_cents, Some(11500L))
  assert_eq(r_fwd.invoices[2].conflict_groups[0].rows.length(), 3)

  assert_eq(r_fwd.invoices[3].invoice_id, "INV-DUP")
  assert_eq(r_fwd.invoices[3].status, @freight_invoice_checker.Matched)
  assert_eq(r_fwd.invoices[3].detail_sum_cents, Some(13000L))
  assert_eq(r_fwd.invoices[3].exact_duplicates.length(), 1)

  assert_eq(r_fwd.invoices[4].invoice_id, "INV-MIXED-FX")
  assert_eq(r_fwd.invoices[4].status, @freight_invoice_checker.Blocked)
  assert_eq(r_fwd.invoices[4].detail_sum_cents, None)
  assert_eq(r_fwd.invoices[4].uncontested_sum_cents, None)
  assert_eq(
    r_fwd.invoices[4].issues[0].code,
    @freight_invoice_checker.MixedCurrency,
  )
}

///|
test "formula-prefixed amount in CSV blocks invoice without silent zero" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let headers = @freight_invoice_checker.parse_invoice_headers_csv(
    "invoice_id,shipment_id,currency,stated_total_cents\nINV-F,S1,USD,1000\n",
  )
  let lines = @freight_invoice_checker.parse_charge_lines_csv(
    "invoice_id,line_key,charge_type,currency,amount_cents\nINV-F,F01,BASE_FREIGHT,USD,=1000\n",
  )
  let rep = @freight_invoice_checker.audit_all(rule, [], headers, lines)
  assert_eq(rep.invoices.length(), 1)
  assert_eq(rep.invoices[0].status, @freight_invoice_checker.Blocked)
  assert_eq(rep.invoices[0].detail_sum_cents, None)
  assert_eq(
    rep.invoices[0].issues[0].code,
    @freight_invoice_checker.InvalidAmount,
  )
}
