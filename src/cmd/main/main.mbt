///|
fn main {
  let rule = @freight_invoice_checker.default_cm_kg_rule()

  // Synthetic demonstration covering GPT baseline T1..T7 (no real customer data).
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

  println(@freight_invoice_checker.render_markdown_report(report))
  println("--- JSON SUMMARY ---")
  println(@freight_invoice_checker.render_json_report(report))
}
