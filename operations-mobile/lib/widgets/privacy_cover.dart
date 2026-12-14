import 'package:flutter/material.dart';
import '../core/theme.dart';
import 'common.dart';

/// Visual privacy, not authentication or device-level screenshot protection.
/// No balance widgets are mounted behind the cover.
class PrivateBalanceCover extends StatelessWidget{
  const PrivateBalanceCover({super.key,required this.onReveal});
  final VoidCallback onReveal;
  @override
  Widget build(BuildContext context){
    final reduced=MediaQuery.of(context).disableAnimations;
    return TweenAnimationBuilder<double>(
      tween:Tween(begin:reduced?1.0:0.0,end:1.0),
      duration:reduced?Duration.zero:const Duration(milliseconds:240),
      curve:Curves.easeOutCubic,
      builder:(context,value,child)=>Transform.scale(
        alignment:Alignment.centerLeft,scaleX:.96+.04*value,child:child),
      child:Material(
        color:SpColors.night,borderRadius:BorderRadius.circular(16),clipBehavior:Clip.antiAlias,
        child:InkWell(onTap:onReveal,child:Stack(children:[
          Positioned(top:0,bottom:0,left:0,width:6,child:ColoredBox(color:SpColors.teal.withValues(alpha:.8))),
          Padding(padding:const EdgeInsets.fromLTRB(18,14,14,18),child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Row(children:[
                const Expanded(child:Row(children:[
                  Icon(Icons.lock_outline_rounded,color:SpColors.onNightSoft,size:15),
                  SizedBox(width:7),
                  Text('Private view',style:TextStyle(color:SpColors.onNightSoft,fontSize:12)),
                ])),
                IconButton(tooltip:'Show financial details',onPressed:onReveal,
                  icon:const Icon(Icons.visibility_outlined,color:Colors.white,size:22)),
              ]),
              const SizedBox(height:9),
              const Center(child:SurePesaLogo(size:31,onDark:true)),
              const SizedBox(height:15),
              const Text('Balances hidden',textAlign:TextAlign.center,
                style:TextStyle(color:SpColors.onNightSoft,fontSize:12)),
            ],
          )),
        ])),
      ));
  }
}
