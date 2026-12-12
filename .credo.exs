%{
  configs: [
    %{
      name: "default",
      strict: true,
      checks: %{
        extra: [
          {Jump.CredoChecks.VacuousTest, []},
          {Jump.CredoChecks.TestHasNoAssertions, []},
          {Jump.CredoChecks.WeakAssertion, []},
          {Jump.CredoChecks.ConditionalAssertion, []},
          {Jump.CredoChecks.AvoidFunctionLevelElse, []},
          {Jump.CredoChecks.AvoidLoggerConfigureInTest, []},
          {Jump.CredoChecks.TopLevelAliasImportRequire, []},
          {Jump.CredoChecks.UndeclaredExternalResource, []}
        ]
      }
    }
  ]
}
