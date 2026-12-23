package presolve

import org.json4s.JValue

/** Shares the Truss report collector with blueprints that import the previous package. */
object ElaborationParameters {
  def report(component: String, fields: (String, JValue)*): Unit =
    truss.ElaborationParameters.report(component, fields: _*)
}
