///|
fn main {
  let rule = @freight_invoice_checker.default_cm_kg_rule()

  // Part 1: Synthetic baseline T1..T7 (weight + Layer-1 invoice reconciliation).
  let parcels_csv = "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\n" +
    "001,A,40,30,50,cm,5,kg\n" +
    "001,B,20,20,20,cm,8.01,kg\n" +
    "1,C,20,20,20,cm,8.01,kg\n" +
    "SHP-MISSING-LEN,D,,30,50,cm,5,kg\n"

  let headers_csv = "invoice_id,shipment_id,currency,stated_total_cents\n" +
    "001,001,USD,13007\n" +
    "1,1,USD,900\n" +
    "INV-DUP,001,USD,13000\n" +
    "INV-CONFLICT,001,USD,13000\n" +
    "INV-MIXED-FX,001,USD,13000\n"

  let charges_csv = "invoice_id,line_key,charge_type,currency,amount_cents\n" +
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

  let parcels = @freight_invoice_checker.parse_parcels_csv(parcels_csv)
  let headers = @freight_invoice_checker.parse_invoice_headers_csv(headers_csv)
  let charges = @freight_invoice_checker.parse_charge_lines_csv(charges_csv)
  let report = @freight_invoice_checker.audit_all(
    rule, parcels, headers, charges,
  )

  // Part 2: 4-quantity (A/B/C/P) Contract Expected vs. Invoice vs. Settled Payment Demo.
  // Contract SHP-135: 40x30x50 cm (5 kg actual) => 12 kg * $10/kg + $15 fuel - $5 rebate = $130 (13000 cents).
  let s_parcels_csv = "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\n" +
    "SHP-135,P1,40,30,50,cm,5,kg\n"
  let s_contracts_csv = "shipment_id,currency,rate_per_unit_cents,fuel_bps,fixed_surcharge_cents,fixed_discount_cents\n" +
    "SHP-135,USD,1000,0,1500,500\n"
  let s_headers_csv = "invoice_id,shipment_id,currency,stated_total_cents\n" +
    "INV-OVERCHARGE,SHP-135,USD,13500\n" +
    "INV-SUM-MISMATCH,SHP-135,USD,13500\n" +
    "INV-UNSETTLED,SHP-135,USD,13500\n" +
    "INV-BOTH-GAPS,SHP-135,USD,13500\n"
  let s_charges_csv = "invoice_id,line_key,charge_type,currency,amount_cents\n" +
    "INV-OVERCHARGE,L1,BASE_FREIGHT,USD,12500\n" +
    "INV-OVERCHARGE,L2,FUEL_SURCHARGE,USD,1500\n" +
    "INV-OVERCHARGE,L3,REBATE,USD,-500\n" +
    "INV-SUM-MISMATCH,L1,BASE_FREIGHT,USD,12000\n" +
    "INV-SUM-MISMATCH,L2,FUEL_SURCHARGE,USD,1500\n" +
    "INV-SUM-MISMATCH,L3,REBATE,USD,-500\n" +
    "INV-UNSETTLED,L1,BASE_FREIGHT,USD,12500\n" +
    "INV-UNSETTLED,L2,FUEL_SURCHARGE,USD,1500\n" +
    "INV-UNSETTLED,L3,REBATE,USD,-500\n" +
    "INV-BOTH-GAPS,L1,BASE_FREIGHT,USD,12000\n" +
    "INV-BOTH-GAPS,L2,FUEL_SURCHARGE,USD,1500\n" +
    "INV-BOTH-GAPS,L3,REBATE,USD,-500\n"
  let s_payments_csv = "invoice_id,receipt_id,currency,net_paid_cents,settlement_status\n" +
    "INV-OVERCHARGE,PAY-1,USD,13500,settled\n" +
    "INV-SUM-MISMATCH,PAY-2,USD,13000,settled\n" +
    "INV-BOTH-GAPS,PAY-3,USD,13500,settled\n"

  let settlement_report = @freight_invoice_checker.audit_settlements(
    rule,
    @freight_invoice_checker.parse_parcels_csv(s_parcels_csv),
    @freight_invoice_checker.parse_contract_pricings_csv(s_contracts_csv),
    @freight_invoice_checker.parse_invoice_headers_csv(s_headers_csv),
    @freight_invoice_checker.parse_charge_lines_csv(s_charges_csv),
    @freight_invoice_checker.parse_payment_receipts_csv(s_payments_csv),
  )

  println(@freight_invoice_checker.render_markdown_report(report))
  println(
    @freight_invoice_checker.render_settlement_markdown_report(
      settlement_report,
    ),
  )
  println("--- JSON SUMMARY ---")
  println(@freight_invoice_checker.render_json_report(report))
  println("--- SETTLEMENT JSON SUMMARY ---")
  println(
    @freight_invoice_checker.render_settlement_json_report(settlement_report),
  )
}
