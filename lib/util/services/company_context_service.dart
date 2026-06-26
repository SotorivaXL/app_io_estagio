import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class CompanyContext {
  final String companyId;
  final DocumentSnapshot<Map<String, dynamic>> companyDoc;
  final bool isCompanyAccount;

  const CompanyContext({
    required this.companyId,
    required this.companyDoc,
    required this.isCompanyAccount,
  });
}

class CompanyContextService {
  CompanyContextService._();

  static final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  static Future<CompanyContext> resolveCurrentCompany(User? user) async {
    if (user == null) {
      throw Exception('Usuário não autenticado.');
    }

    final empresaDoc =
        await _firestore.collection('empresas').doc(user.uid).get();

    if (empresaDoc.exists) {
      return CompanyContext(
        companyId: user.uid,
        companyDoc: empresaDoc,
        isCompanyAccount: true,
      );
    }

    final userDoc = await _firestore.collection('users').doc(user.uid).get();
    if (!userDoc.exists) {
      throw Exception('Documento do usuário não encontrado.');
    }

    final createdBy = userDoc.data()?['createdBy']?.toString();
    if (createdBy == null || createdBy.isEmpty) {
      throw Exception('Empresa vinculada não encontrada.');
    }

    final companyDoc = await _firestore.collection('empresas').doc(createdBy).get();
    if (!companyDoc.exists) {
      throw Exception('Documento da empresa não encontrado.');
    }

    return CompanyContext(
      companyId: createdBy,
      companyDoc: companyDoc,
      isCompanyAccount: false,
    );
  }
}
