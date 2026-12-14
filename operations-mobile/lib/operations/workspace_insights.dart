import 'package:flutter/material.dart';
import 'preview.dart';

/// Computed from current connected accounts, never generated historical data.
class FloatSlice{
  const FloatSlice(this.account,this.total);
  final SampleAccount account;
  final int total;
  double get fraction=>total<=0?0:account.balance/total;
}
List<FloatSlice> floatSlices(OperationsPreview scope){
  if(!scope.wakala)return [];
  final accounts=scope.connected.toList();
  final total=accounts.fold<int>(0,(n,a)=>n+a.balance);
  return accounts.map((a)=>FloatSlice(a,total)).toList(growable:false);
}
Color providerAccent(String provider)=>switch(provider){
  'M-Pesa'=>const Color(0xFF32A65C),
  'Airtel Money'=>const Color(0xFFF0525C),
  'Mixx by Yas'=>const Color(0xFFFFC947),
  'HaloPesa'=>const Color(0xFFF58B38),
  'CRDB'=>const Color(0xFF62B68C),
  'NBC'=>const Color(0xFF83A8EA),
  'NMB'=>const Color(0xFF60C1E8),
  _=>const Color(0xFFC0A39A),
};

class FloatDistributionBar extends StatelessWidget{
  const FloatDistributionBar({super.key,required this.slices});
  final List<FloatSlice> slices;
  @override
  Widget build(BuildContext context){
    final positive=slices.where((s)=>s.account.balance>0).toList();
    return Semantics(label:'Electronic float distribution',child:ClipRRect(borderRadius:BorderRadius.circular(7),
      child:SizedBox(height:8,child:positive.isEmpty?const ColoredBox(color:Color(0x33FFFFFF)):
        Row(children:[for(final s in positive)Expanded(flex:s.account.balance,
          child:ColoredBox(color:providerAccent(s.account.provider)))]))));
  }
}
/// Counts only records in the selected workspace/current session.
Map<PreviewStatus,int> activityCounts(Iterable<PreviewEntry> entries){
  final counts={for(final s in PreviewStatus.values)s:0};
  for(final e in entries){counts[e.status]=counts[e.status]!+1;}
  return counts;
}
