/// Explicit simulator capabilities; not real SIM or bundle detection.
enum TransactionChannel {
  data('Mobile data'), zeroRated('Zero-rated data'), ussd('USSD');
  const TransactionChannel(this.label);
  final String label;
  bool get carriesHttps=>this!=TransactionChannel.ussd;
}
class NetworkCapabilities {
  const NetworkCapabilities({required this.network, this.https=false,
    this.zeroRatedHttps=false,this.ussd=false});
  final bool network,https,zeroRatedHttps,ussd;
  TransactionChannel? get channel {
    if(!network)return null;
    if(https)return TransactionChannel.data;
    if(zeroRatedHttps)return TransactionChannel.zeroRated;
    if(ussd)return TransactionChannel.ussd;
    return null;
  }
}
enum SampleEnvironment {
  withBundle('With data bundle','Normal HTTPS is available.',
    NetworkCapabilities(network:true,https:true,zeroRatedHttps:true,ussd:true)),
  withoutBundle('No data bundle','Operator-sponsored HTTPS is simulated.',
    NetworkCapabilities(network:true,zeroRatedHttps:true,ussd:true)),
  dataUnavailable('Data unavailable','Only USSD signaling is simulated.',
    NetworkCapabilities(network:true,ussd:true)),
  noNetwork('No network','No usable transaction route.',
    NetworkCapabilities(network:false));
  const SampleEnvironment(this.label,this.description,this.capabilities);
  final String label,description;
  final NetworkCapabilities capabilities;
  TransactionChannel? get channel=>capabilities.channel;
}
