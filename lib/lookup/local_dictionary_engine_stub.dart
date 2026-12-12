Future<String> importDictionary(String archive, String staging) async =>
    throw UnsupportedError('On-device dictionaries');

Future<void> loadDictionaries(List<(String, int)> paths) async =>
    throw UnsupportedError('On-device dictionaries');

Future<List<dynamic>> lookupDictionaries(
  String sentence,
  List<int> offsets,
  List<String> order,
  String? dictionary,
) async => throw UnsupportedError('On-device dictionaries');
