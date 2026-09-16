using System.Text.Json;
using System.Text.Json.Serialization;
using Bicep.Core.Parsing;
using Bicep.Core.Syntax;

var serializerOptions = new JsonSerializerOptions
{
    PropertyNameCaseInsensitive = true
};
var input = JsonSerializer.Deserialize<HelperInput>(Console.In.ReadToEnd(), serializerOptions)
    ?? throw new InvalidOperationException("Missing helper input.");

if (input.Function != "parse")
{
    throw new InvalidOperationException($"Unsupported helper function '{input.Function}'.");
}

var parseArgs = input.Args.Deserialize<ParseArgs>(serializerOptions)
    ?? throw new InvalidOperationException("Missing parse arguments.");
var program = new Parser(parseArgs.Content).Program();
var modules = program.Children
    .OfType<ModuleDeclarationSyntax>()
    .Select(module => ParseModule(parseArgs.Content, module))
    .Where(module => module is not null)
    .ToArray();

Console.Write(JsonSerializer.Serialize(new HelperOutput(modules), serializerOptions));

static ModuleReference? ParseModule(string source, ModuleDeclarationSyntax module)
{
    if (module.Path is not StringSyntax { Expressions.Length: 0, SegmentValues.Length: 1 } path)
    {
        return null;
    }

    var reference = path.SegmentValues[0];
    var separator = reference.LastIndexOf(':');
    if (separator < 0 || separator == reference.Length - 1)
    {
        return null;
    }

    var rawLiteral = source.Substring(path.Span.Position, path.Span.Length);
    if (rawLiteral.Length < 2 || rawLiteral[0] != '\'' || rawLiteral[^1] != '\'' ||
        rawLiteral[1..^1] != reference)
    {
        return null;
    }

    var version = reference[(separator + 1)..];
    return new ModuleReference(
        reference,
        version,
        path.Span.Position + 1 + separator + 1,
        version.Length);
}

internal sealed record HelperInput(
    [property: JsonPropertyName("function")] string Function,
    [property: JsonPropertyName("args")] JsonElement Args);

internal sealed record ParseArgs(
    [property: JsonPropertyName("content")] string Content,
    [property: JsonPropertyName("filename")] string Filename);

internal sealed record ModuleReference(
    [property: JsonPropertyName("reference")] string Reference,
    [property: JsonPropertyName("version")] string Version,
    [property: JsonPropertyName("versionStartUtf16")] int VersionStartUtf16,
    [property: JsonPropertyName("versionLengthUtf16")] int VersionLengthUtf16);

internal sealed record HelperOutput(
    [property: JsonPropertyName("result")] IEnumerable<ModuleReference?> Result);
